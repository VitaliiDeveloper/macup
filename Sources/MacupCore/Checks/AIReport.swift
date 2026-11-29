import Darwin
import Foundation

/// What AI coding tools keep (check.sizes), and their retention and memory hints (check.ai_memory). Report only.
enum AIReport {
    static func kb(_ sessions: [ChatSession]) -> Int64 { sessions.reduce(0) { $0 + $1.kb } }

    static func sizes(_ run: Run, atLeast: Int64 = 102_400) {
        let out = run.out, scan = AIChatScan.load(run), now = Date(), hum = Size.hum as (Int64) -> String
        let sessions = scan.projects.flatMap(\.sessions), visible = scan.records.visibleIDs(), archived = scan.records.archivedIDs()
        let total = kb(sessions)
        if total >= atLeast {
            let inArchive = kb(sessions.filter { archived.contains($0.id) && !visible.contains($0.id) })
            let ofGone = kb(sessions.filter { [.worktree, .temporary, .project].contains($0.kind) })
            out.info("Claude Code chats: %s, of which %s in sessions archived in Claude.app and %s of folders that are gone", hum(total), hum(inArchive), hum(ofGone))
        }
        let days = run.settings.aiChatDays, figures = [7, 14, 30, days].map { kb(scan.old(days: $0, now: now)) }
        if figures.max() ?? 0 >= atLeast {
            out.info("Claude Code chats older than 7, 14, 30 days: %s, %s, %s (ai_chat_days = %s frees %s)",
                     hum(figures[0]), hum(figures[1]), hum(figures[2]), String(days), hum(figures[3]))
        }
        let codex = run.env.home + "/.codex", archive = codex + "/archived_sessions"
        // its thread history and state databases belong to the chats too
        let databases = Names.glob(codex, "*.sqlite").filter { !Bash.starts(SafePaths.lastName($0), "logs_") } + [codex + "/sqlite"]
        let chats = Size.walk(codex + "/sessions").kb + Size.kbMany(databases), archiveKB = Size.walk(archive).kb
        if chats + archiveKB >= atLeast {
            out.info("Codex chats: %s, archive %s (oldest %s days); Codex does not delete old chats", hum(chats), hum(archiveKB), String(oldestDays(archive, now: now)))
        }
        let images = Size.walk(codex + "/generated_images").kb, logs = Size.kbMany(Names.glob(codex, "logs_*.sqlite"))
        if images + logs >= atLeast { out.info("Codex generated images: %s; Codex logs: %s", hum(images), hum(logs)) }
    }

    static func oldestDays(_ folder: String, now: Date) -> Int {
        let times = ClaudeProjects.names(folder).compactMap { ClaudeProjects.mtime(folder + "/" + $0) }
        return times.min().map { Int(now.timeIntervalSince1970) - $0 }.map { max(0, $0 / 86400) } ?? 0
    }

    static func memory(_ run: Run) {
        let out = run.out, scan = AIChatScan.load(run), home = run.env.home, now = Date(), paths = run.env.paths
        out.beginSection("AI chats and memory")
        switch scan.records {
        case .unreadable: out.info("Claude.app session records cannot be read, are in a format macup does not know, or are kept elsewhere; no Claude Code chats are offered")
        case .empty: out.info("Claude.app holds no Claude Code session records; no Claude Code chats are offered")
        case .absent, .loaded: break
        }
        if scan.live == nil { out.info("Running Claude Code sessions cannot be read (~/.claude/sessions); no Claude Code chats are offered") }
        if Cleaners.realFolder(home + "/.claude") { retention(run) }
        stillShown(run, scan, now: now)
        for project in scan.projects {
            guard let memory = project.memory else { continue }
            let name = project.folder.map(paths.tildify) ?? Cleaners.base(project.dir)
            if project.kind == .project, let folder = project.folder {
                out.info("Memory of a folder that is gone: %s — if the project was renamed or moved, move %s into the new project's folder in ~/.claude/projects",
                         paths.tildify(folder), paths.tildify(memory))
            }
            let hints = MemoryScan.hints(memory: memory, home: home, untouchedDays: run.settings.memoryDays, now: now)
            // untouched alone would flag a correct, stable memory on every run, forever
            if hints.contains(where: { if case .untouched = $0.reason { return false }; return true }) {
                out.info("Memory that may be stale in %s: %s — ask the agent there to review its memory, or edit it with /memory", name,
                         hints.map { describe($0, run) }.joined(separator: ", "))
            }
            let chars = MemoryScan.indexChars(memory: memory)
            if chars > 2000 { out.info("Memory index of %s: %s characters, about %s tokens in every session", name, String(chars), String(chars / 4)) }
        }
        let codex = Size.kbMany(Names.glob(home + "/.codex", "memories*"))
        if codex > 0 { out.info("Codex memory: %s (Codex consolidates it itself)", Size.hum(codex)) }
    }

    static let shownLines = 10

    /// The oldest sessions Claude.app still shows: macup offers them once they are archived there.
    static func stillShown(_ run: Run, _ scan: AIChatScan, now: Date) {
        let sessions = Dictionary(scan.projects.flatMap(\.sessions).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let old = scan.records.sessions.filter { !$0.archived }.compactMap { record -> (title: String, age: Int, kb: Int64)? in
            guard let session = record.ids.compactMap({ sessions[$0] }).max(by: { $0.newest < $1.newest }) else { return nil }
            let age = Int(now.timeIntervalSince(session.newest) / 86400)
            return age > run.settings.aiChatDays ? (record.title.isEmpty ? session.id : record.title, age, session.kb) : nil
        }.sorted { $0.age > $1.age }
        for shown in old.prefix(shownLines) {
            run.out.info("Still shown in Claude.app, %s days old: %s (%s) — archive it there; macup offers archived chats on the next run",
                         String(shown.age), shown.title, Size.hum(shown.kb))
        }
        if old.count > shownLines {
            run.out.info("…and %s more sessions older than %s days that Claude.app still shows", String(old.count - shownLines), String(run.settings.aiChatDays))
        }
    }

    static func describe(_ hint: MemoryHint, _ run: Run) -> String {
        let i18n = run.out.i18n
        switch hint.reason {
        case .missingPath(let path): return i18n.format("%s (path gone: %s)", args: [hint.file, path])
        case .brokenIndexLink(let target): return i18n.format("%s (link to a missing file: %s)", args: [hint.file, target])
        case .untouched(let days): return i18n.format("%s (untouched %s days)", args: [hint.file, String(days)])
        }
    }

    /// Claude Code's own pruning, as its settings reference describes it: transcripts of sessions started or continued in
    /// Claude.app are kept past cleanupPeriodDays unless desktopSessionCleanupPeriodDays is set.
    static func retention(_ run: Run) {
        let settings = JSONValue.parse(file: run.env.home + "/.claude/settings.json")
        func days(_ key: String) -> Int? {
            guard case .number(let text)? = settings?[key], let value = Double(text), value >= 1 else { return nil }
            return Int(value)
        }
        let terminal = String(days("cleanupPeriodDays") ?? 30)
        if let desktop = days("desktopSessionCleanupPeriodDays") {
            run.out.info("Claude Code deletes chats older than %s days (cleanupPeriodDays), and chats of Claude.app older than %s days (desktopSessionCleanupPeriodDays) even while Claude.app still shows them",
                         terminal, String(desktop))
        } else {
            run.out.info("Claude Code deletes chats older than %s days after it starts (cleanupPeriodDays); chats started or continued in Claude.app are kept", terminal)
        }
    }
}
