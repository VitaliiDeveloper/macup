@testable import MacupCore
import XCTest

/// A fake home with Claude Code's projects, Claude.app's session records and a fake lsof; the real ones are never read.
class AIChatsTestCase: XCTestCase {
    var home = ""
    let day = 86400.0

    var projects: String { home + "/.claude/projects" }
    var records: String { AppRecords.folder(home) + "/account/org" }

    override func setUpWithError() throws {
        home = (NSTemporaryDirectory() as NSString).resolvingSymlinksInPath + "/macup-ai-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: home + "/.config/macup", withIntermediateDirectories: true)
        // the files in ~/open-files are open; without the fake, lsof is not on the PATH and could never tell
        write("bin/lsof", "#!/bin/bash\nprintf 'p1\\ncSomeApp\\nn/\\n'; sed 's/^/n/' \"$HOME/open-files\" 2>/dev/null\n")
        chmod(home + "/bin/lsof", 0o755)
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: home) }

    static func uuid() -> String { UUID().uuidString.lowercased() }

    func write(_ relative: String, _ contents: String = "x") {
        let path = relative.hasPrefix("/") ? relative : home + "/" + relative
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: path, contents: Data(contents.utf8))
    }

    func folder(_ relative: String) {
        try? FileManager.default.createDirectory(atPath: home + "/" + relative, withIntermediateDirectories: true)
    }

    /// Every file and folder under the path, the path itself included, set to `days` ago.
    func age(_ path: String, days: Double) {
        let date = Date().addingTimeInterval(-days * day)
        let all = [path] + (FileManager.default.subpaths(atPath: path) ?? []).map { path + "/" + $0 }
        for item in all { try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: item) }
    }

    /// A project dir for `cwd` with one transcript whose first line has a scratchpad cwd, which must be ignored.
    @discardableResult func session(cwd: String, id: String = uuid(), days: Double = 20, dir: String? = nil) -> (dir: String, id: String) {
        let name = dir ?? ClaudeProjects.encode(cwd)
        write(".claude/projects/\(name)/\(id).jsonl", "{\"cwd\":\"/private/tmp/scratchpad\"}\n{\"type\":\"user\",\"cwd\":\"\(cwd)\"}\n")
        age(projects + "/" + name + "/" + id + ".jsonl", days: days)
        return (projects + "/" + name, id)
    }

    /// `~/.claude/sessions/<pid>-<id>.json` of a `claude` process: this test's own process unless another pid is given; nil
    /// `started` leaves procStart out, as Claude Code does when its ps did not answer.
    func liveSession(_ id: String, host: String? = nil, pid: Int32 = getpid(), started: String?? = .none) {
        let given = started ?? Shell.lstart(Shell.startTime(pid) ?? 0, utc: true).split(separator: "_").joined(separator: " ")
        let fields = ["\"pid\":\(pid)", "\"sessionId\":\"\(id)\""] + [given.map { "\"procStart\":\"\($0)\"" }, host.map { "\"hostSessionId\":\"\($0)\"" }].compactMap { $0 }
        write(".claude/sessions/\(pid)-\(id).json", "{" + fields.joined(separator: ",") + "}")
    }

    @discardableResult func record(_ id: String, archived: Bool, title: String = "Chat", cwd: String? = nil, activeDaysAgo: Double = 30,
                                   name: String = "local_" + uuid()) -> String {
        var fields = ["\"cliSessionId\":\"\(id)\"", "\"isArchived\":\(archived)", "\"title\":\"\(title)\"",
                      "\"lastActivityAt\":\(Int((Date().timeIntervalSince1970 - activeDaysAgo * day) * 1000))"]
        if let cwd { fields.append("\"cwd\":\"\(cwd)\"") }
        write(records + "/\(name).json", "{" + fields.joined(separator: ",") + "}")
        return name
    }

    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    func makeRun(_ argv: [String] = ["check"], config: String = "") throws -> Run {
        try config.write(toFile: home + "/.config/macup/config", atomically: true, encoding: .utf8)
        let env = try Env(["HOME": home, "PATH": home + "/bin:/usr/bin:/bin", "MACUP_PATH": "keep", "MACUP_SYSLIB": home + "/SysLib", "MACUP_APPS": home + "/Apps"])
        let arguments = try Arguments.parse(argv)
        let settings = Settings(config: Config(env: env), env: env, cliSkip: arguments.cliSkip, cliOnly: arguments.cliOnly, cliEnable: arguments.cliEnable,
                                cliLevel: arguments.level)
        let out = Output(i18n: I18n(lang: .en, translations: [:]), colors: .off, fd: open(home + "/out.txt", O_WRONLY | O_CREAT | O_TRUNC, 0o644))
        return Run(env: env, arguments: arguments, settings: settings, shell: Shell(env: env), out: out,
                   report: Report(path: home + "/report.md", body: home + "/body"), lock: RunLock(dir: home + "/lock", held: false), started: Date(), previous: "")
    }

    func printed(_ run: Run) -> String {
        run.out.flush()
        return (try? String(contentsOfFile: home + "/out.txt", encoding: .utf8)) ?? ""
    }
}
