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

struct ProcessTree: Equatable {
    let root: ProcessRow
    /// The root and every process under it, from the same table.
    let members: [ProcessRow]
    let holdsMacup: Bool
    var kb: Int64 { members.reduce(0) { $0 + $1.kb } }
    var count: Int { members.count }
}

/// Which programs were left running after what started them quit, and which Claude Code sessions the Claude app has kept
/// open for a day or more. A program whose parent quits is adopted by launchd (parent pid 1); apps, their helpers and
/// launchd's own jobs live like that on purpose, so they are never listed.
enum ProcessTable {
    static let keep: Set<String> = ["ssh-agent", "gpg-agent", "ssh", "autossh", "mosh-server", "tmux", "screen", "zellij", "dtach", "abduco", "emacs", "caffeinate", "ollama",
                                    "syncthing", "limactl", "colima", "gvproxy", "vfkit", "adb", "sccache", "watchman", "pm2", "nginx", "epmd",
                                    "postgres", "mysqld", "mariadbd", "redis-server", "mongod"]
    static let keepCommand = try! NSRegularExpression(pattern: "mysqld_safe|mariadbd-safe|qemu-system-|GradleDaemon|KotlinCompileDaemon|fsmonitor--daemon|A-server[.]jar|--daemon( |$)")
    static let bundle = try! NSRegularExpression(pattern: "\\.(app|appex|xpc)/Contents/")
    static let systemFolders = ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/", "/Library/Developer/", "/Library/PrivilegedHelperTools/"]
    static let claudeSession = try! NSRegularExpression(pattern: "/Claude/claude-code/.*/MacOS/claude .*--output-format stream-json")
    static let interpreter = try! NSRegularExpression(pattern: "^(bash|sh|zsh|dash|fish|python[0-9.]*|node|ruby|perl[0-9.]*|deno|bun)$")
    static let day = 86400

    /// A row that does not parse still holds its tree (another user's, so the tree is never listed); none at all when even its
    /// pid and parent cannot be read.
    static func parse(_ output: String) -> [ProcessRow] {
        var rows: [ProcessRow] = []
        for line in Bash.lines(output) where !words(line).isEmpty {
            if let row = row(line) {
                rows.append(row)
                continue
            }
            let fields = words(line)
            guard fields.count > 1, let pid = Int(fields[0]), let parent = Int(fields[1]) else { return [] }
            rows.append(ProcessRow(pid: pid, parent: parent, uid: -1, kb: 0, seconds: 0, tty: "", start: "", command: ""))
        }
        return rows
    }

    static func row(_ line: String) -> ProcessRow? {
        var rest = Substring(line).unicodeScalars, fields: [Substring] = []
        while fields.count < 11 {
            rest = rest.drop { $0 == " " }
            let field = rest.prefix { $0 != " " }
            guard !field.isEmpty else { return nil }
            fields.append(Substring(field))
            rest = rest.dropFirst(field.count)
        }
        let command = String(Substring(rest.drop { $0 == " " }))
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

    static func ancestors(of pid: Int, _ rows: [ProcessRow]) -> Set<Int> {
        let parent = parents(rows)
        var seen = Set<Int>(), current = pid
        while current > 1, seen.insert(current).inserted, let up = parent[current] { current = up }
        return seen
    }

    static func strays(_ rows: [ProcessRow], me: Int, ancestors: Set<Int>, minimum: Int) -> [ProcessTree] {
        let roots = rows.filter { $0.uid == me && $0.parent == 1 && !ancestors.contains($0.pid) && $0.seconds >= minimum }
        let owner = owners(rows, roots: Set(roots.map(\.pid)))
        // stopping a tree stops every member, so one member kept, an app's or another user's keeps the whole tree;
        // a terminal that is still open runs it in the background on purpose
        return trees(rows, roots: roots, owner: owner, ancestors: ancestors).filter { tree in
            !tree.members.contains { $0.uid != me || managed($0.command) }
                && (tree.root.tty == "??" || !rows.contains { $0.tty == tree.root.tty && owner[$0.pid] != tree.root.pid })
        }
    }

    static func claudeSessions(_ rows: [ProcessRow], me: Int, ancestors: Set<Int>) -> [ProcessTree] {
        let roots = rows.filter { $0.uid == me && $0.seconds >= day && claudeSession.hasMatch(in: $0.command) && !Bash.holds($0.command, "/Helpers/disclaimer ") }
        return trees(rows, roots: roots, owner: owners(rows, roots: Set(roots.map(\.pid))), ancestors: ancestors)
    }

    /// Apps and their helpers, macOS's own programs, and what people or dev tools keep running on purpose.
    static func managed(_ command: String) -> Bool {
        bundle.hasMatch(in: command) || systemFolders.contains { Bash.starts(command, $0) } || keepCommand.hasMatch(in: command)
            || programs(command).contains { keep.contains($0.lowercased()) }
    }

    /// The names its program may have: the first word, and for a path, the path up to each space, since ps joins the
    /// arguments with spaces and a folder name may hold one; a name that is really an argument only keeps more.
    static func programs(_ command: String) -> [String] {
        let words = words(command)
        guard let first = words.first else { return [] }
        let paths = Bash.starts(first, "/") ? (1...words.count).map { words.prefix($0).joined(separator: " ") } : [first]
        // an ssh master calls itself "ssh: <socket> [mux]"
        return paths.map { path in base(Bash.ends(path, ":") ? String(path.dropLast()) : path) }
    }

    /// What to call it: the script an interpreter runs, else the program.
    static func name(_ command: String) -> String {
        let words = words(command)
        guard let first = words.first else { return "" }
        if interpreter.hasMatch(in: base(first)), let script = words.dropFirst().first(where: { !Bash.starts($0, "-") }) { return base(script) }
        return base(first)
    }

    private static func trees(_ rows: [ProcessRow], roots: [ProcessRow], owner: [Int: Int], ancestors: Set<Int>) -> [ProcessTree] {
        roots.map { root in
            let members = rows.filter { owner[$0.pid] == root.pid }
            return ProcessTree(root: root, members: members, holdsMacup: members.contains { ancestors.contains($0.pid) })
        }
    }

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

    /// launchd's jobs in `launchctl print <domain>`: the running pids of its services block; nil without one.
    static func services(_ printed: String) -> Set<Int>? {
        let lines = Bash.lines(printed)
        guard let open = lines.firstIndex(of: "\tservices = {") else { return nil }
        let block = lines[(open + 1)...].prefix { $0 != "\t}" }
        return Set(block.compactMap(firstNumber).filter { $0 > 0 })
    }

    /// The pid that starts a line of `launchctl list` or of a services block.
    static func firstNumber(_ line: String) -> Int? { Int(words(line.replacingOccurrences(of: "\t", with: " ")).first ?? "") }

    static func words(_ text: String) -> [String] { text.unicodeScalars.split(separator: " ").map { String(String.UnicodeScalarView($0)) } }

    private static func base(_ path: String) -> String {
        path.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false).last.map { String(String.UnicodeScalarView($0)) } ?? path
    }
}
