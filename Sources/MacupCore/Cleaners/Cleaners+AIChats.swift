import Foundation

/// Claude Code's chats and Claude.app's records, read once per run: both cleaners and the report use them.
struct AIChatScan {
    let records: AppRecords
    let projects: [ChatProject]
    /// Sessions whose `claude` still runs; nil when that cannot be read.
    let live: [LiveSession]?

    static func load(_ run: Run) -> AIChatScan {
        if let cached = run.aiChats { return cached }
        let home = run.env.home, live = SessionBusy.live(home: home)
        // the guard needs the transcript ids and the running sessions, and the projects need the records' folders
        let records = AppRecords.load(run, transcriptIDs: ClaudeProjects.transcriptIDs(home: home), live: live ?? [], now: Date())
        let scan = AIChatScan(records: records, projects: ClaudeProjects.scan(home: home, fallbackCwds: records.cwds()), live: live)
        run.aiChats = scan
        return scan
    }

    /// What either task may offer: never a session Claude.app still shows, whose `claude` still runs, or changed in the last
    /// day, nor any when the records or the running sessions cannot be read.
    func offerable(now: Date) -> [ChatSession] {
        guard records.readable, let live else { return [] }
        let kept = records.visibleIDs().union(live.map(\.id)), since = now.addingTimeInterval(-SessionBusy.window)
        return projects.flatMap(\.sessions).filter { !$0.kept && !kept.contains($0.id) && $0.newest < since }
    }

    /// clean.ai_chats_old: sessions of folders still there, older than `days`.
    func old(days: Int, now: Date) -> [ChatSession] {
        let since = now.addingTimeInterval(-Double(days) * 86400)
        return offerable(now: now).filter { $0.kind == .live && !$0.orphaned && $0.newest < since }
    }
}

/// Claude Code chats, only on a pick and to the Trash. Memory, settings and instruction files are never among the paths.
extension Cleaners {
    static func aiChatsGone(_ run: Run) {
        guard run.taskAllowed("clean.ai_chats_gone") else { return }
        let offered = AIChatScan.load(run).offerable(now: Date())
        func of(_ kind: ProjectClass) -> [ChatSession] { offered.filter { !$0.orphaned && $0.kind == kind } }
        let worktrees = of(.worktree), temporary = of(.temporary), gone = of(.project), orphans = offered.filter(\.orphaned)
        registerChats(run, "clean.ai_chats_gone", "chats_gone_worktree", worktrees,
                      format(run, "Claude Code chats of deleted worktrees (%s)", String(worktrees.count)))
        registerChats(run, "clean.ai_chats_gone", "chats_gone_tmp", temporary,
                      format(run, "Claude Code chats of temporary folders (%s)", String(temporary.count)))
        // the folders are named so a renamed project is noticed before the pick
        var folders: [String] = []
        for folder in gone.compactMap(\.folder) where !folders.contains(folder) { folders.append(folder) }
        registerChats(run, "clean.ai_chats_gone", "chats_gone_project", gone,
                      format(run, "Claude Code chats of folders that are gone: %s (%s)", folderList(run, folders), String(gone.count)))
        registerChats(run, "clean.ai_chats_gone", "chats_orphaned", orphans,
                      format(run, "Claude Code session folders without their chat (%s)", String(orphans.count)))
    }

    static func aiChatsOld(_ run: Run) {
        guard run.taskAllowed("clean.ai_chats_old") else { return }
        let days = run.settings.aiChatDays, sessions = AIChatScan.load(run).old(days: days, now: Date())
        registerChats(run, "clean.ai_chats_old", "chats_old", sessions,
                      format(run, "Claude Code chats older than %s days (%s)", String(days), String(sessions.count)))
    }

    static let namedFolders = 3

    static func folderList(_ run: Run, _ folders: [String]) -> String {
        let named = folders.prefix(namedFolders).map(run.env.paths.tildify).joined(separator: ", ")
        return folders.count > namedFolders ? format(run, "%s and %s more", named, String(folders.count - namedFolders)) : named
    }

    static func registerChats(_ run: Run, _ task: String, _ key: String, _ sessions: [ChatSession], _ label: String) {
        guard !sessions.isEmpty else { return }
        // a --pick key from an earlier check must not take sessions that joined the class since
        let source = ([key] + sessions.map(\.id).sorted()).joined(separator: "|")
        run.register(task: task, level: 3, label: label, kb: sessions.reduce(0) { $0 + $1.kb }, kind: .trash,
                     paths: sessions.flatMap(\.paths).joined(separator: "\n"), keySource: source, manual: true, perPathBusy: true)
    }
}
