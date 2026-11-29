import Foundation

/// A row of `ps -Ao pid=,ppid=,uid=,rss=,etime=,tty=,lstart=,command=` in the C locale.
struct ProcessRow: Equatable {
    let pid: Int
    let parent: Int
    let uid: Int
    let kb: Int64
    let seconds: Int
    let tty: String
    /// lstart with "_" for its spaces: with the pid, it tells this process from a later one given the same pid.
    let start: String
    let command: String
}

/// A process and everything under it.
struct ProcessTree: Equatable {
    let root: ProcessRow
    let kb: Int64
    let count: Int
    let holdsMacup: Bool
}

/// Which programs were left running after what started them quit, and which Claude Code sessions the Claude app has kept
/// open for a day or more. A program whose parent quits is adopted by launchd (parent pid 1); apps, their helpers and
/// launchd's own jobs live like that on purpose, so they are never listed.
enum ProcessTable {
    static let keep: Set<String> = ["ssh-agent", "gpg-agent", "ssh", "autossh", "mosh-server", "tmux", "screen", "emacs", "caffeinate", "ollama",
                                    "syncthing", "limactl", "colima", "adb", "sccache", "watchman", "postgres", "mysqld", "mariadbd", "redis-server", "mongod"]
    static let keepCommand = try! NSRegularExpression(pattern: "GradleDaemon|KotlinCompileDaemon|fsmonitor--daemon|A-server[.]jar|--daemon( |$)")
    static let bundle = try! NSRegularExpression(pattern: "\\.(app|appex|xpc)/Contents/")
    static let systemFolders = ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/", "/Library/Developer/", "/Library/PrivilegedHelperTools/"]
    static let claudeSession = try! NSRegularExpression(pattern: "/Claude/claude-code/.*/MacOS/claude .*--output-format stream-json")
    static let interpreter = try! NSRegularExpression(pattern: "^(bash|sh|zsh|dash|fish|python[0-9.]*|node|ruby|perl[0-9.]*|deno|bun)$")
    static let day = 86400

    static func parse(_ output: String) -> [ProcessRow] { Bash.lines(output).compactMap(row) }

    static func row(_ line: String) -> ProcessRow? {
        var rest = Substring(line), fields: [Substring] = []
        while fields.count < 11 {
            rest = rest.drop { $0 == " " }
            let field = rest.prefix { $0 != " " }
            guard !field.isEmpty else { return nil }
            fields.append(field)
            rest = rest.dropFirst(field.count)
        }
        let command = String(rest.drop { $0 == " " })
        guard !command.isEmpty, let pid = Int(fields[0]), let parent = Int(fields[1]), let uid = Int(fields[2]), let kb = Int64(fields[3]) else { return nil }
        return ProcessRow(pid: pid, parent: parent, uid: uid, kb: kb, seconds: seconds(String(fields[4])), tty: String(fields[5]),
                          start: fields[6...10].joined(separator: "_"), command: command)
    }

    /// etime: [[days-]hours:]minutes:seconds.
    static func seconds(_ etime: String) -> Int {
        var days = 0, rest = Substring(etime)
        if let dash = rest.firstIndex(of: "-") {
            days = Int(rest[..<dash]) ?? 0
            rest = rest[rest.index(after: dash)...]
        }
        return days * day + rest.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
    }

    /// The pid and every parent above it.
    static func ancestors(of pid: Int, _ rows: [ProcessRow]) -> Set<Int> {
        let parent = parents(rows)
        var seen = Set<Int>(), current = pid
        while current > 1, seen.insert(current).inserted, let up = parent[current] { current = up }
        return seen
    }

    static func strays(_ rows: [ProcessRow], me: Int, ancestors: Set<Int>, minimum: Int) -> [ProcessTree] {
        let roots = rows.filter { $0.uid == me && $0.parent == 1 && !ancestors.contains($0.pid) && $0.seconds >= minimum && !managed($0.command) }
        let owner = owners(rows, roots: Set(roots.map(\.pid)))
        // a terminal that is still open runs it in the background on purpose
        return trees(rows, roots: roots, owner: owner, ancestors: ancestors).filter { tree in
            tree.root.tty == "??" || !rows.contains { $0.tty == tree.root.tty && owner[$0.pid] != tree.root.pid }
        }
    }

    static func claudeSessions(_ rows: [ProcessRow], me: Int, ancestors: Set<Int>) -> [ProcessTree] {
        let roots = rows.filter { $0.uid == me && $0.seconds >= day && claudeSession.hasMatch(in: $0.command) && !$0.command.contains("/Helpers/disclaimer ") }
        return trees(rows, roots: roots, owner: owners(rows, roots: Set(roots.map(\.pid))), ancestors: ancestors)
    }

    /// Apps and their helpers, macOS's own programs, and what people or dev tools keep running on purpose.
    static func managed(_ command: String) -> Bool {
        var word = base(String(command.prefix { $0 != " " }))
        if word.hasSuffix(":") { word.removeLast() }   // an ssh master calls itself "ssh: <socket> [mux]"
        return bundle.hasMatch(in: command) || systemFolders.contains(where: command.hasPrefix) || keep.contains(word.lowercased()) || keepCommand.hasMatch(in: command)
    }

    /// What to call it: the script an interpreter runs, else the program.
    static func name(_ command: String) -> String {
        let words = command.split(separator: " ").map(String.init)
        guard let first = words.first else { return "" }
        if interpreter.hasMatch(in: base(first)), let script = words.dropFirst().first(where: { !$0.hasPrefix("-") }) { return base(script) }
        return base(first)
    }

    private static func trees(_ rows: [ProcessRow], roots: [ProcessRow], owner: [Int: Int], ancestors: Set<Int>) -> [ProcessTree] {
        roots.map { root in
            let members = rows.filter { owner[$0.pid] == root.pid }
            return ProcessTree(root: root, kb: members.reduce(0) { $0 + $1.kb }, count: members.count, holdsMacup: members.contains { ancestors.contains($0.pid) })
        }
    }

    /// Each process under one of the roots, mapped to that root.
    private static func owners(_ rows: [ProcessRow], roots: Set<Int>) -> [Int: Int] {
        let parent = parents(rows)
        var owner: [Int: Int] = [:]
        for row in rows {
            var current = row.pid, steps = 0
            while !roots.contains(current), current > 1, steps < 1000, let up = parent[current] {
                current = up
                steps += 1
            }
            if roots.contains(current) { owner[row.pid] = current }
        }
        return owner
    }

    private static func parents(_ rows: [ProcessRow]) -> [Int: Int] {
        Dictionary(rows.map { ($0.pid, $0.parent) }, uniquingKeysWith: { first, _ in first })
    }

    private static func base(_ path: String) -> String { path.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? path }
}
