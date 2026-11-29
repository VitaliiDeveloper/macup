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
    /// The folder its own transcript started in, else the dir's only folder.
    let folder: String?
    let kind: ProjectClass
    /// Its id is in more than one dir, or it holds a memory or instruction file: never offered, whatever its age.
    let kept: Bool
}

/// `folder` and `kind` are the dir's only folder, or a live one among several: one dir may hold `my-app` and `my_app`.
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
    /// A memory folder or an instruction file anywhere inside a session keeps it, whatever moved it there.
    static let protectedNames = Set(["memory"] + SafePaths.instructionFiles.map { $0.lowercased() })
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
        var seen: [String: Int] = [:], kinds: [String: ProjectClass] = [:]
        for id in idsByDir.joined() { seen[id, default: 0] += 1 }
        func kindOf(_ folder: String?) -> ProjectClass {
            guard let folder else { return .unknown }
            if let known = kinds[folder] { return known }
            let found = kind(of: folder, home: home)
            kinds[folder] = found
            return found
        }
        return zip(dirs, idsByDir).map { dir, ids in
            let path = projects + "/" + dir, name = Cleaners.base(path)
            let found = ids.compactMap { id -> (id: String, paths: [String], orphaned: Bool, folder: String?)? in
                let transcript = path + "/" + id + ".jsonl", folder = path + "/" + id, edits = history + "/" + id
                if Run.isSymlink(transcript) || Run.isSymlink(folder) || !(Cleaners.isFile(transcript) || Run.isDirectory(folder)) { return nil }
                let hasTranscript = Cleaners.isFile(transcript)
                var paths = hasTranscript ? [transcript] : []
                if Run.isDirectory(folder) { paths.append(folder) }
                // without the transcript, clean.ai_tools already offers the edit backups
                if hasHistory, hasTranscript, seen[id] == 1, Cleaners.realFolder(edits) { paths.append(edits) }
                let sources = hasTranscript ? [transcript] : newestFirst(jsonl(in: folder + "/subagents"))
                return (id, paths, !hasTranscript, chosen(sources.lazy.map { firstMatches(in: $0, dir: name, maxLine: maxLine) }.first { !$0.isEmpty } ?? []))
            }
            var folders: [String] = []
            for folder in found.compactMap(\.folder) where !folders.contains(folder) { folders.append(folder) }
            if folders.isEmpty, let fallback = chosen(fallbackCwds.filter { encode($0) == name }) { folders = [fallback] }
            let only = folders.count == 1 ? folders.first : nil
            let sessions = found.map { session -> ChatSession in
                let sizes = session.paths.map { Size.walk($0, flagged: protectedNames) }
                let folder = session.folder ?? only
                return ChatSession(id: session.id, dir: path, paths: session.paths, kb: sizes.reduce(0) { $0 + $1.kb },
                                   newest: Date(timeIntervalSince1970: TimeInterval(sizes.map(\.newest).max() ?? 0)), orphaned: session.orphaned,
                                   folder: folder, kind: kindOf(folder), kept: seen[session.id] != 1 || sizes.contains(where: \.flagged))
            }
            let folder = only ?? folders.first { kindOf($0) == .live }
            let memory = path + "/memory"
            return ChatProject(dir: path, folder: folder, kind: kindOf(folder), sessions: sessions,
                               memory: Cleaners.realFolder(memory) && !MemoryScan.files(memory).isEmpty ? memory : nil)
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

    static func jsonl(in folder: String) -> [String] {
        names(folder).filter { $0.hasSuffix(".jsonl") }.map { folder + "/" + $0 }.filter(Cleaners.isFile)
    }

    /// The first of a transcript's cwds that exists, else the first.
    static func chosen(_ cwds: [String]) -> String? { cwds.first { access($0, F_OK) == 0 } ?? cwds.first }

    static func newestFirst(_ files: [String]) -> [String] {
        files.map { ($0, mtime($0) ?? 0) }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    static func mtime(_ path: String) -> Int? {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_mtimespec.tv_sec : nil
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
