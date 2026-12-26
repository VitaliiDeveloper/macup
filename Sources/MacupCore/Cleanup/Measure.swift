import Darwin
import Foundation

public final class Measure {
    private final class Walk {
        let path: String
        let eachFolder: Bool
        let file: String
        let timer: Shell.TimedWait?
        let completion = DispatchGroup()
        private(set) var stopped = false
        private var sizes: [String: Int64]?

        init(path: String, eachFolder: Bool, file: String, timer: Shell.TimedWait?) {
            self.path = path
            self.eachFolder = eachFolder
            self.file = file
            self.timer = timer
            if let timer {
                completion.enter()
                Thread { [self] in
                    stopped = timer.wait().stopped
                    completion.leave()
                }.start()
            }
        }

        func size(_ path: String) -> Int64? {
            if sizes == nil {
                completion.wait()
                Interrupt.check()
                var parsed: [String: Int64] = [:]
                if !stopped {
                    let lines = Measure.lines(file)
                    if eachFolder {
                        for line in lines {
                            let fields = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
                            if fields.count == 2, let value = Measure.number(String(fields[0])), parsed[String(fields[1])] == nil {
                                parsed[String(fields[1])] = value
                            }
                        }
                    }
                    parsed[self.path] = Measure.number(Awk.firstField(lines.last ?? ""))
                }
                sizes = parsed
            }
            // A stopped walk is no answer. Retrying each of its children could take hours.
            return stopped ? 0 : sizes?[path]
        }
    }

    private let shell: Shell
    private let body: String
    private let seconds: Int
    private var walks: [String: Walk] = [:]
    private var started = 0

    init(shell: Shell, body: String, seconds: Int) {
        self.shell = shell
        self.body = body
        self.seconds = seconds
    }

    public func start(_ path: String, eachFolder: Bool = false) {
        guard Run.isDirectory(path), !Run.isSymlink(path), !has(path) else { return }
        let file = "\(body).du.\(started)"
        started += 1
        let pid = shell.spawn(eachFolder ? ["du", "-k", "-d", "1", path] : ["du", "-sk", path], stdin: .null, stdout: .file(file), stderr: .null)
        // The watchdog may need ps while the run is changing its own environment.
        let watcher = Shell(env: shell.env)
        watcher.vars = shell.vars
        watcher.signalsToReset = shell.signalsToReset
        let timer = pid.map { Shell.TimedWait($0, shell: watcher, seconds: seconds) }
        walks[path] = Walk(path: path, eachFolder: eachFolder, file: file, timer: timer)
    }

    private func coveringParent(_ path: String) -> Walk? {
        guard let parent = walks[Measure.parent(path)], parent.eachFolder else { return nil }
        return parent
    }

    public func has(_ path: String) -> Bool {
        walks[path] != nil || coveringParent(path) != nil
    }

    public func get(_ path: String) -> Int64 {
        if let size = walks[path]?.size(path) ?? coveringParent(path)?.size(path) { return size }
        return Size.kb(path, shell: shell, seconds: seconds)
    }

    public func forget() {
        stop()
        walks.removeAll()
    }

    func stop() {
        for walk in walks.values { walk.timer?.cancel() }
        for walk in walks.values { walk.completion.wait() }
    }

    /// `${path%/*}`, by scalars: a combining mark after a slash stays a name of its own, as bash sees bytes.
    static func parent(_ path: String) -> String {
        guard let slash = path.unicodeScalars.lastIndex(of: "/") else { return path }
        return String(path.unicodeScalars[..<slash])
    }

    fileprivate static func number(_ value: String, addingTo total: Int64 = 0) -> Int64? {
        guard value.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }) else { return nil }
        return Int64(value).flatMap { Size.addingKB(total, $0) }
    }

    private static func lines(_ file: String) -> [String] {
        Bash.lines(Bash.substitution(String(decoding: FileManager.default.contents(atPath: file) ?? Data(), as: UTF8.self)))
    }
}

extension Run {
    // Unlike a preview, a failed or incomplete measurement must never stand in for zero remaining.
    func cleanupKB(_ paths: String, missingIsZero: Bool = true) -> Int64? {
        var total: Int64 = 0
        for path in Bash.lines(paths) where !path.isEmpty {
            let status = safePaths.pathStatus(path)
            if status == ENOENT && missingIsZero { continue }
            guard status == 0, let answer = shell.capture(["du", "-sk", path], seconds: log.stepSeconds), answer.status == 0,
                  let separator = answer.output.firstIndex(of: "\t"),
                  answer.output[separator...].utf8.elementsEqual("\t\(path)\n".utf8),
                  let sum = Measure.number(String(answer.output[..<separator]), addingTo: total) else { return nil }
            total = sum
        }
        return total
    }

    func recoveredKB(_ paths: String, since before: Int64?, missingIsZero: Bool = true) -> Int64 {
        guard let before, let after = cleanupKB(paths, missingIsZero: missingIsZero) else { return 0 }
        return max(0, before - after)
    }

    // A folder can shrink between du and rename. Only the part that reached the chosen Trash name counts.
    func trashedKB(_ target: String, upTo limit: Int64?, session: Bool = false) -> Int64 {
        guard let limit, limit > 0, safePaths.pathStatus(target) == 0 else { return 0 }
        if session || Files.isRegular(target, followingLinks: false) {
            let measured = Size.walk(target)
            return measured.newest == Int.max ? 0 : min(limit, measured.kb)
        }
        return min(limit, cleanupKB(target, missingIsZero: false) ?? 0)
    }
}
