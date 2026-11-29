import Darwin
import Foundation

/// A Claude Code process that still runs, from `~/.claude/sessions/<pid>.json`; `host` names its Claude.app record.
struct LiveSession: Equatable {
    let id: String
    let host: String?
}

/// A Claude Code session in use goes nowhere: resuming one touches only its transcript, so its folder and edit backups stay with it.
enum SessionBusy {
    static let window = 86400.0

    /// Sessions whose process still runs: `<pid>.json` with its pid alive, and with the start time the file gives when it gives
    /// one in ps's C-locale shape. An idle `claude` in a terminal holds no file of its session open, so lsof cannot tell. A file
    /// whose pid no longer runs is a crash's leftover and says nothing; nil when the folder, or the file of a running pid, cannot
    /// be read.
    static func live(home: String, startTime: (pid_t) -> UInt64? = Shell.startTime) -> [LiveSession]? {
        let folder = home + "/.claude/sessions"
        guard Checks.exists(folder) else { return errno == ENOENT ? [] : nil }
        guard let names = Cleaners.sortedNames(folder) else { return nil }
        var found: [LiveSession] = []
        for name in names where Bash.ends(name, ".json") {
            let named = Int32(name.prefix { $0.isASCII && $0.isNumber })
            if let named, named > 1, startTime(named) == nil { continue }
            guard let data = FileManager.default.contents(atPath: folder + "/" + name),
                  let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let pid = (fields["pid"] as? NSNumber)?.int32Value ?? named, let id = fields["sessionId"] as? String, !id.isEmpty else { return nil }
            guard pid > 1, let time = startTime(pid) else { continue }
            let given = ProcessTable.words(fields["procStart"] as? String ?? "")
            if given.count == 5, ![Shell.lstart(time, utc: true), Shell.lstart(time)].contains(given.joined(separator: "_")) { continue }
            found.append(LiveSession(id: id, host: fields["hostSessionId"] as? String))
        }
        return found
    }

    /// The session a chat path belongs to: `<id>.jsonl`, `<id>` or `file-history/<id>`.
    static func sessionID(of path: String) -> String? {
        let name = SafePaths.lastName(path)
        return ClaudeProjects.sessionID(ofTranscript: name) ?? (ClaudeProjects.isSessionID(name) ? name : nil)
    }

    /// Every folder an open file sits in, and the file itself; nil when lsof could not tell.
    static func openPaths(_ files: [String]?) -> Set<String>? {
        guard let files else { return nil }
        var open = Set<String>()
        for line in files where line.hasPrefix("n/") {
            var path = String(line.dropFirst())
            while !path.isEmpty, open.insert(path).inserted {
                path = Measure.parent(path)
            }
        }
        return open
    }

    /// The paths of one session: modified in the last day, open, lsof could not tell, or a memory or instruction file inside.
    static func busy(_ paths: [String], open: Set<String>?, now: Date) -> Bool {
        guard let open else { return true }
        let since = Int(now.timeIntervalSince1970 - window)
        return paths.contains { path in
            let walked = Size.walk(path, flagged: ClaudeProjects.protectedNames)
            return open.contains(path) || walked.newest > since || walked.flagged
        }
    }
}
