@testable import MacupCore
import XCTest

/// The AI tools lines of check.sizes and check.ai_memory, and the memory hints behind them.
final class AIReportTests: AIChatsTestCase {
    var memory: String { projects + "/-mem/memory" }

    func hints(days: Int = 60) -> [MemoryHint] { MemoryScan.hints(memory: memory, home: home, untouchedDays: days, now: Date()) }

    func report(config: String = "", sizes: Bool = false) throws -> String {
        let run = try makeRun(config: config)
        if sizes { AIReport.sizes(run, atLeast: 0) } else { AIReport.memory(run) }
        return printed(run)
    }

    func testMissingPathHint() {
        folder("there")
        write(memory + "/a.md", "See ~/nope/file, and /Users/x-\(Self.uuid())/also-nope. Kept in ~/there.")
        XCTAssertEqual(hints().map(\.reason).count, 2)
        XCTAssertTrue(hints().contains(MemoryHint(file: "a.md", reason: .missingPath("~/nope/file"))))
        XCTAssertFalse(hints().contains { $0.reason == .missingPath("~/there") })
    }

    func testPathBeforeASpaceIsNotCalledGone() {
        write(memory + "/a.md", "Kept in ~/Library/Application Support/Foo, see ~/nope.")
        XCTAssertEqual(hints().map(\.reason), [.missingPath("~/nope")])
    }

    func testUntouchedHint() {
        write(memory + "/a.md", "plain")
        age(memory + "/a.md", days: 61)
        XCTAssertEqual(hints(), [MemoryHint(file: "a.md", reason: .untouched(days: 61))])
        XCTAssertEqual(hints(days: 90), [])
    }

    func testBrokenIndexLink() {
        write(memory + "/here.md")
        write(memory + "/my note.md")
        write(memory + "/MEMORY.md", "- [x](gone.md) — hook\n- [y](here.md#why)\n- [z](https://example.com)\n- [w](my%20note.md)\n")
        XCTAssertEqual(hints(), [MemoryHint(file: "MEMORY.md", reason: .brokenIndexLink("gone.md"))])
    }

    func testUntouchedAloneIsSilent() throws {
        folder("Projects/Live")
        session(cwd: home + "/Projects/Live")
        let live = projects + "/" + ClaudeProjects.encode(home + "/Projects/Live")
        write(live + "/memory/a.md", "plain")
        age(live + "/memory/a.md", days: 90)
        XCTAssertFalse(try report().contains("may be stale"))
        write(live + "/memory/b.md", "see ~/gone-folder")
        let text = try report()
        XCTAssertTrue(text.contains("Memory that may be stale in ~/Projects/Live: a.md (untouched 90 days), b.md (path gone: ~/gone-folder)"), text)
    }

    func testUnreadableRecordsLine() throws {
        write(records + "/local_x.json", "{")
        XCTAssertTrue(try report().contains("format macup does not know"))
        try FileManager.default.removeItem(atPath: records + "/local_x.json")
        XCTAssertTrue(try report().contains("holds no Claude Code session records"))
        record(Self.uuid(), archived: false)
        XCTAssertFalse(try report().contains("format macup does not know"))
    }

    func testSizesLineCountsArchivedAndGone() throws {
        folder("Projects/Live")
        let archived = session(cwd: home + "/Projects/Live"), shown = session(cwd: home + "/Projects/Live"), gone = session(cwd: home + "/Projects/Gone")
        for (chat, bytes) in [(archived, 300_000), (gone, 100_000), (shown, 50_000)] {
            let file = chat.dir + "/" + chat.id + ".jsonl"
            write(file, ((try? String(contentsOfFile: file, encoding: .utf8)) ?? "") + String(repeating: "p", count: bytes))
        }
        [archived, gone, shown].forEach { age($0.dir + "/" + $0.id + ".jsonl", days: 20) }
        record(archived.id, archived: true)
        record(shown.id, archived: false)
        let sessions = ClaudeProjects.scan(home: home, fallbackCwds: []).flatMap(\.sessions)
        func size(_ id: String) -> String { Size.hum(sessions.first { $0.id == id }!.kb) }
        let total = Size.hum(sessions.reduce(0) { $0 + $1.kb })
        let text = try report(sizes: true)
        XCTAssertTrue(text.contains("Claude Code chats: \(total), of which \(size(archived.id)) in sessions archived in Claude.app and \(size(gone.id)) of folders that are gone"), text)
        XCTAssertTrue(text.contains("Claude Code chats older than 7, 14, 30 days: \(size(archived.id)), \(size(archived.id)), 0 KB (ai_chat_days = 14 frees \(size(archived.id)))"), text)
    }

    func testCodexLines() throws {
        write(".codex/sessions/2026/01/01/rollout-a.jsonl", String(repeating: "c", count: 10000))
        write(".codex/archived_sessions/rollout-b.jsonl.zst")
        age(home + "/.codex/archived_sessions/rollout-b.jsonl.zst", days: 100)
        write(".codex/generated_images/i.png")
        write(".codex/logs_1.sqlite")
        write(".codex/state_5.sqlite", String(repeating: "s", count: 10000))
        write(".codex/memories/m.md")
        let text = try report(sizes: true)
        XCTAssertTrue(text.contains("Codex chats: 24 KB, archive 4 KB (oldest 100 days); Codex does not delete old chats"), text)
        XCTAssertTrue(text.contains("Codex generated images: 4 KB; Codex logs: 4 KB"), text)
        XCTAssertTrue(try report().contains("Codex memory: 4 KB (Codex consolidates it itself)"))
    }

    func testGoneProjectMemoryFlaggedOnlyForProjectClass() throws {
        for cwd in [home + "/Projects/App/.claude/worktrees/w", "/private/tmp/macup-test-\(Self.uuid())/p", home + "/Projects/Gone"] {
            write(projects + "/" + ClaudeProjects.encode(cwd) + "/memory/a.md")
            session(cwd: cwd)
        }
        let lines = try report().split(separator: "\n").filter { $0.contains("Memory of a folder that is gone") }
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].contains("~/Projects/Gone"), String(lines[0]))
    }

    func testVisibleOldSessionListed() throws {
        folder("Projects/Live")
        let old = session(cwd: home + "/Projects/Live"), fresh = session(cwd: home + "/Projects/Live", days: 3)
        record(old.id, archived: false, title: "Old chat")
        record(fresh.id, archived: false, title: "Fresh chat")
        let text = try report()
        XCTAssertTrue(text.contains("Still shown in Claude.app, 20 days old: Old chat"), text)
        XCTAssertFalse(text.contains("Fresh chat"))
    }

    func testStillShownLinesAreCapped() throws {
        folder("Projects/Live")
        for index in 0..<12 { record(session(cwd: home + "/Projects/Live", days: Double(20 + index)).id, archived: false, title: "Chat \(index)") }
        let text = try report()
        XCTAssertEqual(text.components(separatedBy: "Still shown in Claude.app").count - 1, 10)
        XCTAssertTrue(text.contains("days old: Chat 11 "), text)
        XCTAssertFalse(text.contains("Chat 0 "))
        XCTAssertTrue(text.contains("…and 2 more sessions older than 14 days that Claude.app still shows"))
    }

    func testRetentionLine() throws {
        XCTAssertFalse(try report().contains("cleanupPeriodDays"))
        folder(".claude")
        XCTAssertTrue(try report().contains("older than 30 days after it starts (cleanupPeriodDays); chats started or continued in Claude.app are kept"))
        write(".claude/settings.json", "{\"cleanupPeriodDays\": 10, \"desktopSessionCleanupPeriodDays\": 45}")
        XCTAssertTrue(try report().contains("older than 10 days (cleanupPeriodDays), and chats of Claude.app older than 45 days"))
    }

    func testBigIndexLine() throws {
        folder("Projects/Live")
        session(cwd: home + "/Projects/Live")
        write(projects + "/" + ClaudeProjects.encode(home + "/Projects/Live") + "/memory/MEMORY.md", String(repeating: "m", count: 2400))
        XCTAssertTrue(try report().contains("Memory index of ~/Projects/Live: 2400 characters, about 600 tokens in every session"))
    }
}
