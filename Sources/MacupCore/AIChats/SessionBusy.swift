import Foundation

/// A Claude Code session in use goes nowhere: resuming one touches only its transcript, so its folder and edit backups stay with it.
enum SessionBusy {
    static let window = 86400.0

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
