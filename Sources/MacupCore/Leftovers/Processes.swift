import Darwin
import Foundation

/// Programs left running. A program whose parent quits is adopted by launchd (parent pid 1). Apps, their helpers and
/// launchd's own jobs live like that on purpose; a script, a test run or an MCP server whose terminal or tool went away does
/// too, and then nothing ever stops it. A check lists those (clean.stray_processes); one is stopped, with everything it
/// started, only when picked by its own number or its key. Claude Code sessions the Claude app keeps open are only counted.
enum Processes {
    struct Process: Equatable {
        var pid: pid_t
        var parent: pid_t
        var uid: uid_t
        var kb: Int64
        var seconds: Int64
        var tty: String
        var command: String
        /// The program's own path (proc_pidpath), filled for those adopted by launchd: a command line may be a bare name.
        var executable = ""
    }

    struct Tree: Equatable {
        var root: Process
        var count: Int
        var kb: Int64
        var holdsMacup: Bool
    }

    static let psFields = "pid=,ppid=,uid=,rss=,etime=,tty=,command="

    /// `ps -Ao pid=,ppid=,uid=,rss=,etime=,tty=,command=`: six fields, then the command with its own spaces.
    static func parse(_ text: String) -> [Process] {
        Bash.lines(text).compactMap { line in
            var fields: [String] = [], rest = Substring(line)
            for _ in 0..<6 {
                rest = rest.drop { $0 == " " || $0 == "\t" }
                let field = rest.prefix { $0 != " " && $0 != "\t" }
                guard !field.isEmpty else { return nil }
                fields.append(String(field))
                rest = rest.dropFirst(field.count)
            }
            let command = String(rest.drop { $0 == " " || $0 == "\t" })
            guard let pid = pid_t(fields[0]), let parent = pid_t(fields[1]), let uid = uid_t(fields[2]), let kb = Int64(fields[3]),
                  let seconds = elapsed(fields[4]), !command.isEmpty else { return nil }
            return Process(pid: pid, parent: parent, uid: uid, kb: kb, seconds: seconds, tty: fields[5], command: command)
        }
    }

    /// ps's etime, `[[dd-]hh:]mm:ss`, in seconds.
    static func elapsed(_ text: String) -> Int64? {
        var days: Int64 = 0, clock = Substring(text)
        if let dash = clock.firstIndex(of: "-") {
            guard let value = Int64(clock[..<dash]) else { return nil }
            days = value
            clock = clock[clock.index(after: dash)...]
        }
        var seconds: Int64 = 0
        for part in clock.split(separator: ":", omittingEmptySubsequences: false) {
            guard let value = Int64(part) else { return nil }
            seconds = seconds * 60 + value
        }
        return days * 86400 + seconds
    }

    /// Programs people leave running on purpose, and dev tools' own servers that detach from what starts them. Lowercase:
    /// screen's server calls itself SCREEN, an ssh master "ssh: <socket> [mux]".
    static let kept: Set<String> = ["ssh-agent", "gpg-agent", "ssh", "autossh", "mosh-server", "tmux", "screen", "emacs", "caffeinate", "ollama",
                                    "syncthing", "limactl", "colima", "adb", "sccache", "watchman", "postgres", "mysqld", "mariadbd", "redis-server", "mongod"]
    static let keptCommand = try! NSRegularExpression(pattern: "GradleDaemon|KotlinCompileDaemon|fsmonitor--daemon|A-server[.]jar|--daemon( |$)")
    /// macOS's own places, and apps with their helpers, extensions and XPC services.
    static let systemPlaces = ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/", "/Library/Developer/", "/Library/PrivilegedHelperTools/"]
    static let bundles = [".app/Contents/", ".appex/Contents/", ".xpc/Contents/"]
    static let claudeSession = try! NSRegularExpression(pattern: "/Claude/claude-code/.*/MacOS/claude .*--output-format stream-json")

    /// What a person would call it: the script an interpreter runs, else the program.
    static func name(_ command: String) -> String {
        let words = command.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        func base(_ word: String) -> String { word.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? word }
        let program = base(words.first ?? "")
        if program.range(of: "^(bash|sh|zsh|dash|fish|python[0-9.]*|node|ruby|perl[0-9.]*|deno|bun)$", options: .regularExpression) != nil,
           let script = words.dropFirst().first(where: { !$0.hasPrefix("-") }) { return base(script) }
        return program
    }

    static func isKept(_ command: String) -> Bool {
        var program = name(command.split(separator: " ").first.map(String.init) ?? "").lowercased()
        if program.hasSuffix(":") { program.removeLast() }
        return kept.contains(program) || keptCommand.hasMatch(in: command)
    }

    static func isManaged(_ command: String) -> Bool {
        bundles.contains { command.contains($0) } || systemPlaces.contains { command.hasPrefix($0) }
    }

    /// The process and the ones above it, up to launchd.
    static func ancestors(of pid: pid_t, in table: [Process]) -> Set<pid_t> {
        let parent = Dictionary(table.map { ($0.pid, $0.parent) }, uniquingKeysWith: { first, _ in first })
        var out = Set<pid_t>(), current = pid
        while current > 1, out.insert(current).inserted, let next = parent[current] { current = next }
        return out
    }

    /// For each process, the root among `roots` it was started under, if any.
    static func rootOf(_ table: [Process], _ roots: Set<pid_t>) -> [pid_t: pid_t] {
        let parent = Dictionary(table.map { ($0.pid, $0.parent) }, uniquingKeysWith: { first, _ in first })
        var out: [pid_t: pid_t] = [:]
        for process in table {
            var current = process.pid, steps = 0
            while !roots.contains(current), current > 1, steps < 1000, let next = parent[current] { current = next; steps += 1 }
            if roots.contains(current) { out[process.pid] = current }
        }
        return out
    }

    static func trees(_ roots: [Process], in table: [Process], ancestors: Set<pid_t>) -> [Tree] {
        let owner = rootOf(table, Set(roots.map(\.pid)))
        return roots.map { root in
            let members = table.filter { owner[$0.pid] == root.pid }
            return Tree(root: root, count: members.count, kb: members.reduce(0) { $0 + $1.kb }, holdsMacup: members.contains { ancestors.contains($0.pid) })
        }
    }

    /// Left running: adopted by launchd, this user's, not a launchd job, not an app or macOS's own, not kept on purpose, old
    /// enough, and not on a terminal that something else still uses (put in the background there on purpose). One with macup
    /// inside is never a candidate: its root is one of macup's ancestors.
    static func strays(_ table: [Process], me: uid_t, ancestors: Set<pid_t>, launchdJobs: Set<pid_t>, minimum: Int64) -> [Tree] {
        let roots = table.filter { process in
            process.parent == 1 && process.uid == me && !launchdJobs.contains(process.pid) && !ancestors.contains(process.pid)
                && process.seconds >= minimum && !isManaged(process.command) && !isManaged(process.executable) && !isKept(process.command)
        }
        let owner = rootOf(table, Set(roots.map(\.pid)))
        let open = roots.filter { root in
            root.tty != "??" && table.contains { $0.tty == root.tty && owner[$0.pid] != root.pid }
        }.map(\.pid)
        return trees(roots.filter { !open.contains($0.pid) }, in: table, ancestors: ancestors)
    }

    /// Claude Code sessions of the Claude app open for a day or more, each with what it started (MCP servers, tools).
    static func claudeSessions(_ table: [Process], me: uid_t, ancestors: Set<pid_t>) -> [Tree] {
        let roots = table.filter { process in
            process.uid == me && process.seconds >= 86400 && claudeSession.hasMatch(in: process.command) && !process.command.contains("/Helpers/disclaimer ")
        }
        return trees(roots, in: table, ancestors: ancestors)
    }

    // MARK: on this Mac

    static func table(_ run: Run) -> [Process] {
        parse(run.shell.capture(["ps", "-Ao", psFields], stdin: .inherit).output).map { process in
            var process = process
            if process.parent == 1 { process.executable = executable(process.pid) }
            return process
        }
    }

    static func executable(_ pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 4096)   // PROC_PIDPATHINFO_MAXSIZE
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
    }

    static func launchdJobs(_ run: Run) -> Set<pid_t> {
        Set(Bash.lines(run.shell.capture(["launchctl", "list"], stdin: .inherit).output).compactMap { line in
            line.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.flatMap { pid_t($0) }
        })
    }

    static func folder(_ run: Run, _ pid: pid_t) -> String {
        Bash.lines(run.shell.capture(["lsof", "-a", "-p", String(pid), "-d", "cwd", "-Fn"], stdin: .inherit).output)
            .first { $0.hasPrefix("n") }.map { String($0.dropFirst()) } ?? ""
    }

    static func minimum(_ run: Run) -> Int64 {
        run.env.straySecsHook.flatMap { Int64($0) }.flatMap { $0 > 0 ? $0 : nil } ?? 3600   // younger ones may still be starting up
    }

    static func age(_ seconds: Int64, _ i18n: I18n) -> String {
        if seconds >= 86400 { return i18n.format("%s d", args: [String(seconds / 86400)]) }
        if seconds >= 3600 { return i18n.format("%s h", args: [String(seconds / 3600)]) }
        return i18n.format("%s min", args: [String(seconds / 60)])
    }

    static func strays(_ run: Run) -> [Tree] {
        let table = table(run)
        return strays(table, me: getuid(), ancestors: ancestors(of: getpid(), in: table), launchdJobs: launchdJobs(run), minimum: minimum(run))
    }

    static func registerCandidates(_ run: Run) {
        guard run.taskAllowed("clean.stray_processes") else { return }
        let i18n = run.out.i18n, paths = run.env.paths
        for tree in strays(run) {
            guard let start = Shell.startTime(tree.root.pid) else { continue }
            let folder = folder(run, tree.root.pid)
            var info = [i18n.format("What: %s", args: [String(tree.root.command.prefix(120))]),
                        i18n.format("Started %s ago in %s.", args: [age(tree.root.seconds, i18n), folder.isEmpty ? "?" : paths.tildify(folder)]),
                        i18n.translate("Why: what started it has quit, and neither macOS nor an app looks after it.")]
            if tree.count > 1 { info.append(i18n.format("It started %s more processes; they stop with it.", args: [String(tree.count - 1)])) }
            info.append(i18n.translate("Stopping: it is asked to quit, and stopped after 5 seconds if it does not; what it has not saved is lost."))
            let label = i18n.format("%s · left running for %s (%s of memory)", args: [name(tree.root.command), age(tree.root.seconds, i18n), Size.hum(tree.kb)])
            run.register(task: "clean.stray_processes", level: 3, label: label, kb: 0, kind: .cmd, paths: "proc:\(tree.root.pid):\(start)",
                         info: info.joined(separator: "\n"), manual: true)
        }
    }

    /// `proc:<pid>:<start>`: asked again right before, the same process (pid and start time) and still left running; then
    /// it and everything it started get SIGTERM, and SIGKILL 5 seconds later.
    static func stop(_ run: Run, _ key: String) -> Cleanup.KeyResult {
        let parts = key.split(separator: ":")
        guard parts.count == 3, let pid = pid_t(parts[1]), pid > 1, let start = UInt64(parts[2]) else {
            run.log.append("macup refused process: \(key)\n")
            return (1, nil)
        }
        guard Shell.startTime(pid) == start, strays(run).contains(where: { $0.root.pid == pid }) else {
            let label = run.candidates.list.first { $0.paths == key }?.label ?? String(pid)
            run.out.info("%s: no longer running or no longer left over, skipped", label)
            return (2, nil)
        }
        let all = run.shell.descendants(of: pid)
        run.log.append("macup stops \(pid) and what it started: \(all.map(String.init).joined(separator: " "))\n")
        run.shell.stop(all, known: [pid: start])
        for _ in 0..<20 where Shell.startTime(pid) == start { usleep(50_000) }   // SIGKILL is not instant
        return (Shell.startTime(pid) == start ? 1 : 0, nil)
    }

    /// check.memory: every session open in the Claude app keeps a Claude Code process, with its memory.
    static func sessions(_ run: Run) {
        let table = table(run), i18n = run.out.i18n
        let sessions = claudeSessions(table, me: getuid(), ancestors: ancestors(of: getpid(), in: table))
        guard !sessions.isEmpty else { return }
        run.out.info("Claude Code sessions open in the Claude app for a day or more: %s, %s of memory", String(sessions.count), Size.hum(sessions.reduce(0) { $0 + $1.kb }))
        for session in sessions {
            let folder = folder(run, session.root.pid)
            var line = "\(folder.isEmpty ? "?" : run.env.paths.tildify(folder)) · \(age(session.root.seconds, i18n)) · \(Size.hum(session.kb))"
            if session.holdsMacup { line += " · " + i18n.translate("this session") }
            run.out.sub(line)
        }
    }
}
