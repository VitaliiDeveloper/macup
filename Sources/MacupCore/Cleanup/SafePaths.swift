import Darwin

public struct SafePaths {
    public let home: String
    public let projectDirs: String

    /// Candidates store paths one per line. Reject ambiguous names before joining them.
    static func singleLine(_ path: String) -> Bool {
        !path.utf8.contains(10) && !path.utf8.contains(0)
    }

    /// Check every component below HOME, including the final name. External project and system paths start at /.
    func pathStatus(_ path: String) -> Int32 {
        guard path.hasPrefix("/"), Self.singleLine(path) else { return EINVAL }
        var current = Bash.starts(path, home + "/") ? home : ""
        var info = stat()
        for part in path.utf8.dropFirst(current.utf8.count).split(separator: UInt8(ascii: "/")) {
            current += "/" + String(decoding: part, as: UTF8.self)
            guard lstat(current, &info) == 0 else { return errno }
            if info.st_mode & S_IFMT == S_IFLNK { return ELOOP }
        }
        return 0
    }

    /// Anchor operations below HOME (which can itself live under /var) or at the filesystem root.
    func openDirectory(_ path: String) -> Int32 {
        guard path.hasPrefix("/"), Self.singleLine(path), !path.utf8.split(separator: UInt8(ascii: "/")).contains(where: { $0.elementsEqual("..".utf8) }) else {
            errno = EINVAL
            return -1
        }
        let flags = O_SEARCH | O_CLOEXEC
        if Cleaners.same(path, home) { return open(home, flags) }
        guard Bash.starts(path, home + "/") else { return open(path, flags | O_NOFOLLOW_ANY) }
        let root = open(home, flags)
        guard root >= 0 else { return -1 }
        defer { close(root) }
        let relative = String(decoding: path.utf8.dropFirst(home.utf8.count + 1), as: UTF8.self)
        guard !relative.isEmpty, relative.utf8.first != UInt8(ascii: "/") else { errno = EINVAL; return -1 }
        return openat(root, relative, flags | O_NOFOLLOW_ANY)
    }

    func withParent(_ path: String, _ operation: (Int32, String) -> Bool) -> Bool {
        let name = Self.lastName(path)
        guard !name.isEmpty, name != ".", name != "..", Self.singleLine(name) else { errno = EINVAL; return false }
        let parent = openDirectory(Measure.parent(path))
        guard parent >= 0 else { return false }
        defer { close(parent) }
        var info = stat()
        guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return false }
        guard info.st_mode & S_IFMT != S_IFLNK else { errno = ELOOP; return false }
        return operation(parent, name)
    }

    func remove(_ path: String, shell: Shell, stderr: Shell.Out, onPartial: (() -> Void)? = nil) -> Bool {
        withParent(path) { parent, name in
            let target = "./" + name
            // With -f, rm reports success even if the target vanished after the last check.
            guard let onPartial else {
                guard let process = shell.spawn(["rm", "-r", target], stdin: .null, stderr: stderr, directory: parent) else { return false }
                return Shell.wait(process) == 0
            }
            // A recursive rm can fail after unlinking descendants. Drain -v without saving their names in memory or the log.
            var output: [Int32] = [0, 0]
            guard pipe(&output) == 0 else { return false }
            defer { close(output[0]) }
            let process = shell.spawn(["rm", "-rv", target], stdin: .null, stdout: .fd(output[1]), stderr: stderr, directory: parent)
            close(output[1])
            guard let process else { return false }
            let prefix = (target + "/").utf8
            var buffer = [UInt8](repeating: 0, count: 16_384)
            var reported = false
            while true {
                let count = read(output[0], &buffer, buffer.count)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { break }
                if !reported && buffer.prefix(count).starts(with: prefix) { reported = true }
            }
            if Shell.wait(process) == 0 { return true }
            if reported { onPartial() }
            return false
        }
    }

    func move(_ path: String, to target: String) -> Bool {
        withParent(path) { parent, name in
            let destination = openDirectory(Measure.parent(target))
            guard destination >= 0 else { return false }
            defer { close(destination) }
            return renameatx_np(parent, name, destination, Self.lastName(target), UInt32(RENAME_EXCL)) == 0
        }
    }

    public func allows(_ path: String) -> Bool {
        guard [0, ENOENT].contains(pathStatus(path)) else { return false }
        return allowsLocation(path)
    }

    func allowsLocation(_ path: String) -> Bool {
        if aiPath(path) || worktreePath(path) { return true }
        var probe = path
        if !(Bash.starts(path, home + "/Library/") || Bash.starts(path, home + "/.")) {
            guard inProjects(path), SafePaths.artifactOK(path) else { return false }
            // a build folder in a Claude Code worktree is judged as if the worktree were the project: */.claude/* stays refused elsewhere
            if let worktree = enclosingWorktree(path) {
                probe = Measure.parent(Measure.parent(Measure.parent(worktree))) + "/" + SafePaths.lastName(worktree) + String(path.dropFirst(worktree.count))
            }
        }
        if SafePaths.never.contains(where: { fnmatch($0, probe, 0) == 0 }) { return false }
        let support = home + "/Library/Application Support"
        if Bash.starts(path, support + "/") { return SafePaths.inCacheFolder(String(decoding: path.utf8.dropFirst(support.utf8.count), as: UTF8.self)) }
        return true
    }

    static let instructionFiles = ["MEMORY.md", "CLAUDE.md", "AGENTS.md", "GEMINI.md"]

    /// Updaters keep downloaded updates in Sparkle and ShipIt folders until they are installed.
    static let never = ["*/../*", "*/..", "*/./*", "*/.", "*/.codex/sessions*", "*/.codex/archived_sessions*", "*/deno/location_data", "*/deno/location_data/*",
                        "*.sqlite", "*/User", "*/User/*", "*/Backups", "*/Backups/*", "*/gradle.properties", "*/settings.xml", "*/.android/avd*",
                        "*/.android/*key*", "*/.ssh*", "*/.gnupg*", "*/Keychains*", "*/.aws", "*/.aws/*", "*/.kube", "*/.kube/*", "*/.netrc",
                        "*/.config", "*/.config/*", "*/.claude", "*/.claude/*", "*/org.sparkle-project.Sparkle", "*/org.sparkle-project.Sparkle/*",
                        "*.ShipIt", "*.ShipIt/*", "*/.codex/memories*"] + instructionFiles.map { "*/" + $0 }

    public func aiPath(_ path: String) -> Bool {
        if Bash.holds(path, "/../") || Bash.ends(path, "/..") || Bash.holds(path, "/./") || Bash.ends(path, "/.") { return false }
        func after(_ prefix: String) -> String { String(decoding: path.utf8.dropFirst(prefix.utf8.count), as: UTF8.self) }
        let claude = home + "/.claude", history = claude + "/file-history/", projects = claude + "/projects/"
        if Bash.starts(path, history) {
            let rest = after(history)
            return !rest.isEmpty && SafePaths.isIdentifier(rest) && SafePaths.noSymlink([claude, claude + "/file-history"])
        }
        // a session's transcript and folder, exactly one dir deep: memory or any name Claude Code adds later never matches
        if Bash.starts(path, projects) {
            let parts = after(projects).unicodeScalars.split(separator: "/", omittingEmptySubsequences: false).map { String(String.UnicodeScalarView($0)) }
            guard parts.count == 2, !parts[0].isEmpty, SafePaths.isIdentifier(parts[0]),
                  ClaudeProjects.isSessionID(parts[1]) || ClaudeProjects.sessionID(ofTranscript: parts[1]) != nil else { return false }
            return SafePaths.noSymlink([claude, claude + "/projects", projects + parts[0]])
        }
        let support = home + "/Library/Application Support/"
        guard Bash.starts(path, support) else { return false }
        let rest = after(support)
        guard Bash.holds(rest, "/User/workspaceStorage/"), rest.utf8.filter({ $0 == UInt8(ascii: "/") }).count < 4, !Bash.holds(rest, "//"),
              !Bash.starts(rest, "/") else { return false }
        let name = SafePaths.lastName(rest)
        return !name.isEmpty && !Bash.starts(name, ".") && SafePaths.isIdentifier(name)
    }

    /// `<repo>/.claude/worktrees/<name>` in a project folder, reached through no symlink: the worktree cleaner's own.
    public func worktreePath(_ path: String) -> Bool {
        let holder = Measure.parent(path), claude = Measure.parent(holder)
        guard !Bash.holds(path, "/../"), !Bash.holds(path, "/./"), inProjects(claude),
              SafePaths.lastName(holder) == "worktrees", SafePaths.lastName(claude) == ".claude", SafePaths.isIdentifier(SafePaths.lastName(path)),
              !SafePaths.lastName(path).isEmpty else { return false }
        return SafePaths.noSymlink([claude, holder])
    }

    func enclosingWorktree(_ path: String) -> String? {
        var folder = Measure.parent(path)
        while folder.count > 1 {
            if worktreePath(folder) { return folder }
            folder = Measure.parent(folder)
        }
        return nil
    }

    static func noSymlink(_ folders: [String]) -> Bool { !folders.contains(where: Run.isSymlink) }

    /// `${path##*/}`, by scalars.
    static func lastName(_ path: String) -> String {
        guard let slash = path.unicodeScalars.lastIndex(of: "/") else { return path }
        return String(path.unicodeScalars[path.unicodeScalars.index(after: slash)...])
    }

    static func isIdentifier(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { ("0"..."9").contains($0) || ("A"..."Z").contains($0) || ("a"..."z").contains($0) || $0 == "-" }
    }

    public static func artifactOK(_ path: String) -> Bool {
        let folder = Measure.parent(path)
        func has(_ name: String) -> Bool { access("\(folder)/\(name)", F_OK) == 0 }
        switch lastName(path) {
        case "node_modules": return has("package.json")
        case "Pods": return has("Podfile")
        case ".build": return has("Package.swift")
        case ".dart_tool": return has("pubspec.yaml")
        case ".next": return has("package.json")
        case "target": return has("Cargo.toml") || has("pom.xml")
        case "build": return has("build.gradle") || has("build.gradle.kts")
        default: return false
        }
    }

    static func inCacheFolder(_ path: String) -> Bool {
        CacheTables.electronCaches.contains { Bash.holds(path + "/", "/\($0)/") }
    }

    public func projectRoots() -> [String] {
        configuredProjectRoots().filter(Run.isDirectory)
    }

    func configuredProjectRoots() -> [String] {
        let paths = Paths(home: home)
        return projectDirs.split(separator: ",", omittingEmptySubsequences: false).compactMap { entry -> String? in
            var folder = paths.expand(entry.trimmingCharacters(in: .whitespacesAndNewlines))
            if Bash.ends(folder, "/") { folder.unicodeScalars.removeLast() }
            guard !folder.isEmpty, !folder.utf8.elementsEqual(home.utf8), !Bash.starts(home + "/", folder + "/") else { return nil }
            return folder
        }
    }

    public func inProjects(_ path: String) -> Bool {
        projectRoots().contains { Bash.starts(path, $0 + "/") }
    }
}
