import Darwin
import Foundation

enum ProjectClass { case live, worktree, temporary, project, unknown }

/// `<dir>/<id>.jsonl`, `<dir>/<id>/` and `~/.claude/file-history/<id>/`, whichever are there.
struct ChatSession {
    let id: String
    let dir: String
    let paths: [String]
    let kb: Int64
    let newest: Date
    let orphaned: Bool
    /// Its id is in more than one dir, or it holds a memory or instruction file: never offered, whatever its age.
    let kept: Bool
}

struct ChatProject {
    let dir: String
    let folder: String?
    let kind: ProjectClass
    let sessions: [ChatSession]
    /// The memory folder, when it holds at least one file.
    let memory: String?
}

/// Claude Code's chats in `~/.claude/projects`: which folder each project dir belongs to, and its sessions.
enum ClaudeProjects {
    static let maxLine = 1 << 20
    static let maxBytes = 4 << 20
    static let filesAfterMatch = 10
    /// A memory folder or an instruction file anywhere inside a session keeps it, whatever moved it there.
    static let protectedNames: Set<String> = ["memory", "memory.md", "claude.md", "agents.md", "gemini.md"]
    static let temporaryRoots = ["/private/tmp/", "/tmp/", "/private/var/folders/", "/var/folders/"]

    /// A lowercase UUID: the only names that count as sessions, so a folder Claude Code adds later is never taken for one.
    static func isSessionID(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard bytes.count == 36 else { return false }
        return bytes.indices.allSatisfy { index in
            [8, 13, 18, 23].contains(index) ? bytes[index] == UInt8(ascii: "-")
                : (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[index]) || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(bytes[index])
        }
    }

    /// Claude Code's dir name for a folder: every UTF-16 unit outside [A-Za-z0-9] becomes "-", as its JavaScript replace does.
    static func encode(_ path: String) -> String {
        String(path.utf16.map { unit -> Character in
            let alphanumeric = (0x30...0x39).contains(unit) || (0x41...0x5A).contains(unit) || (0x61...0x7A).contains(unit)
            return alphanumeric ? Character(Unicode.Scalar(UInt8(unit))) : "-"
        })
    }

    static func projectsFolder(_ home: String) -> String? {
        let claude = home + "/.claude", projects = claude + "/projects"
        return Cleaners.realFolder(claude) && Cleaners.realFolder(projects) ? projects : nil
    }

    static func names(_ folder: String) -> [String] { Cleaners.sortedNames(folder) ?? [] }

    static func sessionID(ofTranscript name: String) -> String? {
        guard name.hasSuffix(".jsonl") else { return nil }
        let id = String(name.dropLast(6))
        return isSessionID(id) ? id : nil
    }

    static func projectDirs(_ projects: String) -> [String] {
        names(projects).filter { Cleaners.realFolder(projects + "/" + $0) }
    }

    /// The ids of the transcripts on disk, by name only.
    static func transcriptIDs(home: String) -> Set<String> {
        guard let projects = projectsFolder(home) else { return [] }
        return Set(projectDirs(projects).flatMap { names(projects + "/" + $0).compactMap(sessionID(ofTranscript:)) })
    }

    static func scan(home: String, fallbackCwds: [String]) -> [ChatProject] {
        guard let projects = projectsFolder(home) else { return [] }
        let history = home + "/.claude/file-history", hasHistory = Cleaners.realFolder(history)
        let dirs = projectDirs(projects)
        let idsByDir = dirs.map { dir in sessionIDs(in: projects + "/" + dir) }
        var seen: [String: Int] = [:]
        for id in idsByDir.joined() { seen[id, default: 0] += 1 }
        return zip(dirs, idsByDir).map { dir, ids in
            let path = projects + "/" + dir
            let sessions = ids.compactMap { id -> ChatSession? in
                let transcript = path + "/" + id + ".jsonl", folder = path + "/" + id, edits = history + "/" + id
                if Run.isSymlink(transcript) || Run.isSymlink(folder) || !(Cleaners.isFile(transcript) || Run.isDirectory(folder)) { return nil }
                let hasTranscript = Cleaners.isFile(transcript), shared = seen[id] != 1
                var paths = hasTranscript ? [transcript] : []
                if Run.isDirectory(folder) { paths.append(folder) }
                // without the transcript, clean.ai_tools already offers the edit backups
                if hasHistory, hasTranscript, !shared, Cleaners.realFolder(edits) { paths.append(edits) }
                let sizes = paths.map { Size.walk($0, flagged: protectedNames) }
                return ChatSession(id: id, dir: path, paths: paths, kb: sizes.reduce(0) { $0 + $1.kb },
                                   newest: Date(timeIntervalSince1970: TimeInterval(sizes.map(\.newest).max() ?? 0)), orphaned: !hasTranscript,
                                   kept: shared || sizes.contains(where: \.flagged))
            }
            let folder = projectFolder(path, fallbackCwds: fallbackCwds)
            let memory = path + "/memory"
            return ChatProject(dir: path, folder: folder, kind: kind(of: folder, home: home), sessions: sessions,
                               memory: Cleaners.realFolder(memory) && holdsFile(memory) ? memory : nil)
        }
    }

    static func sessionIDs(in dir: String) -> [String] {
        var ids: [String] = [], seen = Set<String>()
        for name in names(dir) {
            guard let id = sessionID(ofTranscript: name) ?? (isSessionID(name) && Run.isDirectory(dir + "/" + name) ? name : nil),
                  seen.insert(id).inserted else { continue }
            ids.append(id)
        }
        return ids
    }

    static func holdsFile(_ folder: String) -> Bool {
        guard let walker = FileManager.default.enumerator(atPath: folder) else { return false }
        while let name = walker.nextObject() as? String {
            if walker.fileAttributes?[.type] as? FileAttributeType == .typeRegular, !name.isEmpty { return true }
        }
        return false
    }

    static func kind(of folder: String?, home: String) -> ProjectClass {
        guard let folder else { return .unknown }
        if access(folder, F_OK) == 0 { return .live }
        // a folder macup may not look into (privacy settings) is not a folder that is gone
        guard errno == ENOENT || errno == ENOTDIR else { return .unknown }
        let worktree = Bash.holds(folder, "/.claude/worktrees/")
        // a folder in the home folder is never temporary, though test homes live under /private/var/folders
        if Bash.starts(folder, home + "/") {
            guard Cleaners.folderGone(folder, home: home) else { return .unknown }
            return worktree ? .worktree : .project
        }
        guard temporaryRoots.contains(where: { Bash.starts(folder, $0) }), !Bash.holds(folder, "/../") else { return .unknown }
        return worktree ? .worktree : .temporary
    }

    /// The first cwd in the dir's transcripts (newest first, then subagents') that encodes to the dir's name and exists, else the
    /// first that encodes to it; then Claude.app's records. Each transcript is read only up to its first matching line.
    static func projectFolder(_ dir: String, fallbackCwds: [String], maxLine: Int = maxLine) -> String? {
        let name = Cleaners.base(dir)
        let transcripts = names(dir).filter { $0.hasSuffix(".jsonl") }.map { dir + "/" + $0 }.filter(Cleaners.isFile)
        let subagents = names(dir).filter(isSessionID).flatMap { id -> [String] in
            let folder = dir + "/" + id + "/subagents"
            return names(folder).filter { $0.hasSuffix(".jsonl") }.map { folder + "/" + $0 }.filter(Cleaners.isFile)
        }
        var first: String?
        func existing(_ cwds: [String]) -> String? {
            if first == nil { first = cwds.first }
            return cwds.first { access($0, F_OK) == 0 }
        }
        var afterMatch = 0
        for file in newestFirst(transcripts) + newestFirst(subagents) {
            if let found = existing(firstMatches(in: file, dir: name, maxLine: maxLine)) { return found }
            // a project that is gone would otherwise have every transcript read on every check
            if first != nil { afterMatch += 1 }
            if afterMatch > filesAfterMatch { break }
        }
        return existing(fallbackCwds.filter { encode($0) == name }) ?? first
    }

    static func newestFirst(_ files: [String]) -> [String] {
        func mtime(_ path: String) -> Int {
            var info = stat()
            return lstat(path, &info) == 0 ? info.st_mtimespec.tv_sec : 0
        }
        return files.map { ($0, mtime($0)) }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    /// The cwds on the first line of the file that has one encoding to `dir`, within its first `maxBytes`. A line longer than
    /// `maxLine` is skipped, never held.
    static func firstMatches(in file: String, dir: String, maxLine: Int) -> [String] {
        guard let handle = FileHandle(forReadingAtPath: file) else { return [] }
        defer { try? handle.close() }
        var line = Data(), skipping = false, read = 0
        func matches() -> [String] { skipping ? [] : cwds(in: line).filter { encode($0) == dir } }
        while read < maxBytes, let chunk = try? handle.read(upToCount: 1 << 16), !chunk.isEmpty {
            read += chunk.count
            var start = chunk.startIndex
            while start < chunk.endIndex {
                let end = chunk[start...].firstIndex(of: 0x0A) ?? chunk.endIndex
                if !skipping {
                    line.append(chunk[start..<end])
                    if line.count > maxLine { skipping = true; line = Data() }
                }
                guard end < chunk.endIndex else { break }
                let found = matches()
                if !found.isEmpty { return found }
                line = Data()
                skipping = false
                start = end + 1
            }
        }
        return matches()
    }

    /// Every `"cwd":"…"` value in a JSON line, its escapes read.
    static func cwds(in line: Data) -> [String] {
        let key = Data("\"cwd\":\"".utf8)
        var found: [String] = [], from = line.startIndex
        while let range = line[from...].firstRange(of: key) {
            var index = range.upperBound, escaped = false
            while index < line.endIndex, escaped || line[index] != UInt8(ascii: "\"") {
                escaped = !escaped && line[index] == UInt8(ascii: "\\")
                index += 1
            }
            guard index < line.endIndex else { break }
            if case .string(let value)? = JSONValue.parse(line[(range.upperBound - 1)...index]), !value.isEmpty { found.append(value) }
            from = index + 1
        }
        return found
    }
}
