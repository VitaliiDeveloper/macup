import Darwin
import Foundation

public final class Run {
    public let env: Env
    public let arguments: Arguments
    public let settings: Settings
    public let selection: Selection
    public let shell: Shell
    public let out: Output
    public let log: RunLog
    let report: Report
    let lock: RunLock
    let started: Date
    public let mode: String
    public let previous: String

    public var diskTotal: Int64 = 1
    public var freeBefore: Int64 = 0
    public var memFree = ""
    public var batteryCycles = ""
    public var batteryMax = ""
    public var swap: Int64 = 0
    public var swapMeasured = false
    public var freed: Int64 = 0
    public var didClean = false
    /// Programs left running that a pick stopped: nothing freed on disk.
    public var stopped = 0
    /// What was moved to the Trash: freed only when it is emptied.
    public var trashed: Int64 = 0
    /// What became of each item this run was to clean, for --json.
    public var outcomes: [Cleanup.ItemOutcome] = []
    /// --events: the lines another program reads while the run goes; nil without it.
    public var events: Events?
    var storage: StorageReport?
    public var parts: [String] = []
    public var health: [Health] = []
    public var updateItems: [UpdateItem] = []
    public var updateSources: [String: String] = [:]
    /// Apps whose newest version could not be found out: from the App Store, and those that update themselves.
    public var notCompared: [String] = []
    /// The apps in the apps folders and, for those that update themselves, whether each is up to date.
    public var apps: [(app: InstalledApp, answer: AppAnswer?)] = []
    var appScan = AppScan()
    public var unseen: [(part: String, what: String)] = []
    var lastMeasuring = ""
    public var potAuto: Int64 = 0
    public var potMore: Int64 = 0
    public var potTrash: Int64 = 0
    public var updated: [String] = []
    public var skipped: [String] = []
    public let candidates = Candidates()
    public let measure: Measure
    public let sudo: SudoKeep
    var leftovers: Leftovers.State?
    var aiChats: AIChatScan?
    var executeRecords: (at: Date, records: AppRecords)?
    var reportDone = false
    var quietDescriptor: Int32?

    init(env: Env, arguments: Arguments, settings: Settings, shell: Shell, out: Output, report: Report, lock: RunLock, started: Date, previous: String) {
        self.env = env
        self.arguments = arguments
        self.settings = settings
        selection = Selection(settings)
        self.shell = shell
        self.out = out
        self.report = report
        self.lock = lock
        self.started = started
        self.previous = previous
        log = RunLog(raw: report.raw, stepSeconds: settings.stepSeconds)
        shell.probeSeconds = settings.stepSeconds > 0 ? min(60, settings.stepSeconds) : 60
        measure = Measure(shell: shell, body: report.body, seconds: settings.stepSeconds)
        sudo = SudoKeep(shell: shell)
        mode = Run.mode(arguments)
    }

    static func mode(_ arguments: Arguments) -> String {
        let mode = arguments.dry ? "check" : !arguments.doUpdate ? "clean" : !arguments.doClean ? "update" : "all"
        return arguments.deep ? mode + "+deep" : mode
    }


    public func task(_ id: String) -> Bool { (arguments.apps && id == "update.apps") || selection.runs(id) }
    public func taskAllowed(_ id: String) -> Bool { selection.allowed(id) }
    public var updates: Bool { !arguments.dry && arguments.doUpdate }
    public var cleans: Bool { !arguments.dry && arguments.doClean }
    /// A run that only stopped programs has freed nothing to report.
    public var showsFreed: Bool { didClean || (cleans && stopped == 0) }
    public var wantsUpdates: Bool { arguments.doUpdate || arguments.dry }
    public var wantsCleanup: Bool { arguments.doClean || arguments.dry }

    @discardableResult public func run(_ argv: [String]) -> Int32 { shell.run(argv, log: log, output: out) }

    public func doneUpdate(_ fmt: String, _ args: String...) { updated.append(out.i18n.format(fmt, args: args)) }

    public func versionLine(_ name: String, _ old: String, _ new: String) {
        guard !new.isEmpty else { return }
        if !old.isEmpty, old != new {
            out.ok("%s: %s → %s", name, old, new)
            updated.append("\(name) \(old) → \(new)")
        } else {
            out.ok("%s %s", name, new)
        }
    }

    public func lines(_ text: String) {
        for line in Bash.lines(text) where !line.isEmpty { out.sub(line) }
    }

    public static func count(_ text: String) -> Int {
        Bash.lines(text).filter { !$0.isEmpty }.count
    }

    public func kb(_ path: String) -> Int64 { Size.kb(path, shell: shell, seconds: log.stepSeconds) }

    /// How long a tool that only answers a question (a version, a status) may take: a hung one would keep the lock.
    var probeSeconds: Int { shell.probeSeconds }

    public func kbl(_ paths: String) -> Int64 {
        Bash.lines(paths).filter { !$0.isEmpty && !Run.isSymlink($0) }.reduce(0) { $0 + kb($1) }
    }

    public static func isSymlink(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFLNK
    }

    public static func isDirectory(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    }

    public static func date(_ format: String, _ time: time_t = Darwin.time(nil)) -> String {
        var seconds = time
        var parts = tm()
        localtime_r(&seconds, &parts)
        var buffer = [CChar](repeating: 0, count: 64)
        strftime(&buffer, buffer.count, format, &parts)
        return String(cString: buffer)
    }

    var seconds: Int { Int(Date().timeIntervalSince(started)) }

    static func duration(_ seconds: Int) -> String { "\(seconds / 60)m \(seconds % 60)s" }
}

public final class SudoKeep {
    let shell: Shell
    public var asked = false
    private var stopping: DispatchSemaphore?

    init(shell: Shell) { self.shell = shell }

    public func keepAlive() {
        guard stopping == nil else { return }
        let semaphore = DispatchSemaphore(value: 0)
        stopping = semaphore
        let loopShell = Shell(env: shell.env)   // its own environment: the main thread may still add to the run's
        loopShell.signalsToReset = shell.signalsToReset
        Thread { [loopShell] in
            while semaphore.wait(timeout: .now() + 50) == .timedOut {
                if loopShell.tl(0, ["sudo", "-n", "-v"], stdin: .null, stdout: .null, stderr: .null) != 0 { break }
            }
        }.start()
    }

    public func stop() {
        stopping?.signal()
        stopping = nil
        if asked { _ = shell.tl(0, ["sudo", "-k"], stderr: .null) }
        asked = false
    }
}
