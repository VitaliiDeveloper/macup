import Darwin
import Foundation

/// clean.stray_processes, and the Claude Code sessions check.memory counts, on this Mac's process table. A program left
/// running is stopped only when a person picks it by its own number or key, never by a range, `enable` or a plain clean.
enum Strays {
    static let task = "clean.stray_processes"
    static let keyPrefix = "proc:"

    static func register(_ run: Run) {
        guard run.taskAllowed(task) else { return }
        let i18n = run.out.i18n
        for tree in found(run, table(run)) {
            let root = tree.root, age = age(root.seconds, i18n)
            var info = [i18n.format("What: %s", args: [String(String.UnicodeScalarView(root.command.unicodeScalars.prefix(120)))]),
                        i18n.format("Started %s ago in %s.", args: [age, run.arguments.dry ? folder(run, root.pid) : "?"]),
                        i18n.translate("Why: what started it has quit, and neither macOS nor an app looks after it.")]
            if tree.count > 1 { info.append(i18n.format("It started %s more processes, which stop with it: %s", args: [String(tree.count - 1), names(tree, i18n)])) }
            info.append(i18n.translate("Stopping: it is asked to quit, and stopped after 5 seconds if it does not; what it has not saved is lost."))
            run.register(task: task, level: 3, label: i18n.format("%s · left running for %s (%s of memory)", args: [ProcessTable.name(root.command), age, Size.hum(tree.kb)]),
                         kb: 0, kind: .cmd, paths: "\(keyPrefix)\(root.pid):\(root.start)", info: info.joined(separator: "\n"), manual: true)
        }
    }

    /// Asked again right before: the same process (pid and start time), still left running. Then TERM to the tree that
    /// table shows, each member pinned to its start time there, and KILL after 5 seconds to what is still there. A process
    /// it starts after that table is read is not stopped; launchd adopts it, and the next check lists it on its own.
    static func stop(_ run: Run, _ key: String, label: String) -> Cleanup.KeyResult {
        let parts = key.dropFirst(keyPrefix.count).split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let number = Int32(parts[0]), number > 1 else {
            run.log.append("macup refused pid: \(key)\n")
            return (1, nil)
        }
        let pid = pid_t(number), start = String(parts[1]), rows = table(run)
        guard let tree = found(run, rows).first(where: { $0.root.pid == Int(pid) && $0.root.start == start }),
              let started = Shell.startTime(pid), lstart(started) == start else {
            run.out.info("%s: no longer running or no longer left over, skipped", label)
            return (2, nil)
        }
        let known = pinned(tree, me: Int(getuid()), startTime: Shell.startTime)
        run.log.append("macup stops \(pid) and what it started: \(known.keys.sorted().map { String($0) }.joined(separator: " "))\n")
        run.shell.stop(known.keys.sorted(), known: known)
        // launchd reaps it a moment after the KILL
        var waits = 0
        while Shell.startTime(pid) == started, waits < 20 {
            usleep(50_000)
            waits += 1
        }
        return (Shell.startTime(pid) == started ? 1 : 0, nil)
    }

    static func claudeSessions(_ run: Run) {
        let rows = table(run), sessions = ProcessTable.claudeSessions(rows, me: Int(getuid()), ancestors: ancestors(rows))
        guard !sessions.isEmpty else { return }
        let i18n = run.out.i18n
        run.out.info("Claude Code sessions open in the Claude app for a day or more: %s, %s of memory",
                     String(sessions.count), Size.hum(sessions.reduce(0) { $0 + $1.kb }))
        for session in sessions {
            let line = "\(folder(run, session.root.pid)) · \(age(session.root.seconds, i18n)) · \(Size.hum(session.kb))"
            run.out.sub(session.holdsMacup ? line + " · " + i18n.translate("this session") : line)
        }
    }

    /// Strays that are not launchd's jobs; none when launchctl cannot say which those are.
    static func found(_ run: Run, _ rows: [ProcessRow]) -> [ProcessTree] {
        // as root, every adopted system process would count as this user's
        guard getuid() != 0 else { return [] }
        let trees = ProcessTable.strays(rows, me: Int(getuid()), ancestors: ancestors(rows), minimum: 3600)
        guard !trees.isEmpty, let jobs = launchdJobs(run) else { return [] }
        return trees.filter { !jobs.contains($0.root.pid) }
    }

    static func table(_ run: Run) -> [ProcessRow] {
        let answer = run.shell.timedCapture(30, ["env", "LC_ALL=C", "ps", "-Ao", "pid=,ppid=,uid=,rss=,etime=,tty=,lstart=,command="], stdin: .null)
        return answer.status == 0 ? ProcessTable.parse(String(decoding: answer.data, as: UTF8.self)) : []
    }

    static func ancestors(_ rows: [ProcessRow]) -> Set<Int> { ProcessTable.ancestors(of: Int(getpid()), rows) }

    /// `launchctl list` names the jobs of the session macup runs in; over ssh that may leave out the login's own agents,
    /// which `launchctl print gui/<uid>` names.
    static func launchdJobs(_ run: Run) -> Set<Int>? {
        let listed = run.shell.timedCapture(30, ["launchctl", "list"], stdin: .null)
        let printed = run.shell.timedCapture(30, ["launchctl", "print", "gui/\(getuid())"], stdin: .null)
        let lines = Bash.lines(String(decoding: listed.data, as: UTF8.self))
        guard listed.status == 0, printed.status == 0, let first = lines.first, Bash.starts(first, "PID"),
              let services = ProcessTable.services(String(decoding: printed.data, as: UTF8.self)) else { return nil }
        return services.union(lines.dropFirst().compactMap(ProcessTable.firstNumber))
    }

    /// What a stop signals: this user's members whose start time is still the one the table gave, each pinned to it.
    static func pinned(_ tree: ProcessTree, me: Int, startTime: (pid_t) -> UInt64?) -> [pid_t: UInt64] {
        var known: [pid_t: UInt64] = [:]
        for member in tree.members where member.uid == me {
            let memberPid = pid_t(member.pid)
            if let time = startTime(memberPid), lstart(time) == member.start { known[memberPid] = time }
        }
        return known
    }

    /// The other members' names, five at most.
    static func names(_ tree: ProcessTree, _ i18n: I18n) -> String {
        var unique: [String] = []
        for name in tree.members.filter({ $0.pid != tree.root.pid }).map({ ProcessTable.name($0.command) }) where !unique.contains(name) { unique.append(name) }
        let shown = unique.prefix(5).joined(separator: ", ")
        return unique.count > 5 ? i18n.format("%s and %s more", args: [shown, String(unique.count - 5)]) : shown
    }

    static func folder(_ run: Run, _ pid: Int) -> String {
        let answer = run.shell.timedCapture(10, ["lsof", "-a", "-p", String(pid), "-d", "cwd", "-Fn"], stdin: .null)
        let line = Bash.lines(String(decoding: answer.data, as: UTF8.self)).first { $0.hasPrefix("n") } ?? ""
        return line.count > 1 ? run.env.paths.tildify(String(line.dropFirst())) : "?"
    }

    static func age(_ seconds: Int, _ i18n: I18n) -> String {
        if seconds >= ProcessTable.day { return i18n.format("%s d", args: [String(seconds / ProcessTable.day)]) }
        if seconds >= 3600 { return i18n.format("%s h", args: [String(seconds / 3600)]) }
        return i18n.format("%s min", args: [String(seconds / 60)])
    }

    /// A start time as ps's lstart shows it in the C locale, its spaces as "_".
    static func lstart(_ microseconds: UInt64) -> String {
        var seconds = time_t(microseconds / 1_000_000), parts = tm()
        localtime_r(&seconds, &parts)
        var buffer = [CChar](repeating: 0, count: 64)
        strftime(&buffer, buffer.count, "%a %b %e %H:%M:%S %Y", &parts)
        return String(cString: buffer).split(separator: " ").joined(separator: "_")
    }
}
