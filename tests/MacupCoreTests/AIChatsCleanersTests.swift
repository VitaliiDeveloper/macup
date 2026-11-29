@testable import MacupCore
import XCTest

/// The two cleaners: what each offers, and what neither ever offers.
final class AIChatsCleanersTests: AIChatsTestCase {
    func candidates(config: String = "") throws -> [String: Candidate] {
        let run = try makeRun(config: config)
        Cleaners.aiChatsGone(run)
        Cleaners.aiChatsOld(run)
        let names = ["of deleted worktrees": "chats_gone_worktree", "of temporary folders": "chats_gone_tmp", "of folders that are gone": "chats_gone_project",
                     "session folders without": "chats_orphaned", "chats older than": "chats_old"]
        return Dictionary(uniqueKeysWithValues: run.candidates.list.map { candidate in
            (names.first { candidate.label.contains($0.key) }?.value ?? candidate.label, candidate)
        })
    }

    func paths(_ candidate: Candidate?) -> [String] { Bash.lines(candidate?.paths ?? "").filter { !$0.isEmpty } }

    func testGoneClassesBecomeSeparateCandidates() throws {
        let worktree = session(cwd: home + "/Projects/App/.claude/worktrees/w"), temporary = session(cwd: "/private/tmp/macup-test-\(Self.uuid())/p")
        let gone = session(cwd: home + "/Projects/Gone")
        let found = try candidates()
        XCTAssertEqual(Set(found.keys), ["chats_gone_worktree", "chats_gone_tmp", "chats_gone_project"])
        XCTAssertEqual(paths(found["chats_gone_worktree"]), [worktree.dir + "/" + worktree.id + ".jsonl"])
        XCTAssertEqual(paths(found["chats_gone_tmp"]), [temporary.dir + "/" + temporary.id + ".jsonl"])
        XCTAssertEqual(paths(found["chats_gone_project"]), [gone.dir + "/" + gone.id + ".jsonl"])
        XCTAssertEqual(found["chats_gone_project"]?.label, "Claude Code chats of folders that are gone: ~/Projects/Gone (1)")
        for candidate in found.values {
            XCTAssertFalse(candidate.auto)
            XCTAssertEqual(candidate.kind, .trash)
            XCTAssertEqual(candidate.level, 3)
            XCTAssertTrue(candidate.perPathBusy)
            XCTAssertTrue(candidate.visible)
        }
    }

    func testGoneFolderListIsCapped() throws {
        for name in ["A", "B", "C", "D", "E"] { session(cwd: home + "/Projects/\(name)") }
        XCTAssertEqual(try candidates()["chats_gone_project"]?.label,
                       "Claude Code chats of folders that are gone: ~/Projects/A, ~/Projects/B, ~/Projects/C and 2 more (5)")
    }

    func testMemoryNeverInPaths() throws {
        let gone = session(cwd: home + "/Projects/Gone")
        write(".claude/projects/\(Cleaners.base(gone.dir))/memory/a.md")
        write(".claude/projects/\(Cleaners.base(gone.dir))/MEMORY.md")
        write(".claude/projects/\(Cleaners.base(gone.dir))/CLAUDE.md")
        let all = try candidates().values.flatMap(paths)
        XCTAssertFalse(all.isEmpty)
        XCTAssertFalse(all.contains { $0.contains("memory") || $0.contains("MEMORY") || $0.contains("CLAUDE.md") })
    }

    func testVisibleAppSessionNotOffered() throws {
        let shown = session(cwd: home + "/Projects/App/.claude/worktrees/w")
        let hidden = session(cwd: home + "/Projects/App/.claude/worktrees/w", dir: Cleaners.base(shown.dir))
        record(shown.id, archived: false)
        record(hidden.id, archived: true)
        XCTAssertEqual(paths(try candidates()["chats_gone_worktree"]), [hidden.dir + "/" + hidden.id + ".jsonl"])
    }

    func testUnreadableRecordsOfferNothing() throws {
        folder("Projects/Live")
        session(cwd: home + "/Projects/Gone")
        session(cwd: home + "/Projects/Live")
        write(projects + "/" + ClaudeProjects.encode(home + "/Projects/Gone") + "/" + Self.uuid() + "/x")
        write(records + "/local_x.json", "{")
        XCTAssertTrue(try candidates().isEmpty)
    }

    func testRenamedKeysOfferNothing() throws {
        let gone = session(cwd: home + "/Projects/Gone")
        write(records + "/local_x.json", "{\"sessionId\":\"\(gone.id)\",\"archived\":true}")
        XCTAssertTrue(try candidates().isEmpty)
    }

    func testOldOffersOnlyArchivedOrUnknownSessions() throws {
        folder("Projects/Live")
        let cwd = home + "/Projects/Live"
        let archived = session(cwd: cwd), unknown = session(cwd: cwd), visible = session(cwd: cwd), fresh = session(cwd: cwd, days: 3)
        record(archived.id, archived: true)
        record(visible.id, archived: false)
        let found = try candidates()
        XCTAssertEqual(Set(found.keys), ["chats_old"])
        XCTAssertEqual(Set(paths(found["chats_old"])), [archived.dir + "/" + archived.id + ".jsonl", unknown.dir + "/" + unknown.id + ".jsonl"])
        XCTAssertFalse(paths(found["chats_old"]).contains { $0.contains(visible.id) || $0.contains(fresh.id) })
        XCTAssertEqual(found["chats_old"]?.label, "Claude Code chats older than 14 days (2)")
    }

    func testOldRespectsThreshold() throws {
        folder("Projects/Live")
        session(cwd: home + "/Projects/Live")
        XCTAssertTrue(try candidates(config: "ai_chat_days = 30\n").isEmpty)
        XCTAssertNotNil(try candidates(config: "ai_chat_days = 7\n")["chats_old"])
    }

    func testOrphanInUnknownDirOffered() throws {
        let id = Self.uuid()
        write(".claude/projects/-Users-me-unknown/\(id)/subagents/a.jsonl", "{\"cwd\":\"/nowhere\"}")
        age(projects + "/-Users-me-unknown/\(id)", days: 20)
        session(cwd: home + "/Projects/Other", dir: "-Users-me-unknown")
        let found = try candidates()
        XCTAssertEqual(Set(found.keys), ["chats_orphaned"])
        XCTAssertEqual(paths(found["chats_orphaned"]), [projects + "/-Users-me-unknown/" + id])
    }

    func testKeptSessionsNotOffered() throws {
        let id = Self.uuid()
        session(cwd: home + "/Projects/App/.claude/worktrees/w", id: id)
        session(cwd: home + "/Projects/Gone", id: id)
        let odd = session(cwd: home + "/Projects/Other/.claude/worktrees/x")
        write(".claude/projects/\(Cleaners.base(odd.dir))/\(odd.id)/CLAUDE.md")
        age(odd.dir + "/" + odd.id, days: 20)
        XCTAssertTrue(try candidates().isEmpty)
    }

    func testUnknownDirChatsKept() throws {
        session(cwd: home + "/Projects/Other", dir: "-Users-me-unknown")
        session(cwd: "/Volumes/Ext-\(Self.uuid())/p")
        XCTAssertTrue(try candidates().isEmpty)
    }

    func testRecentSessionNotOffered() throws {
        session(cwd: home + "/Projects/App/.claude/worktrees/w", days: 1.0 / 24)
        XCTAssertTrue(try candidates().isEmpty)
    }

    /// A renamed project: its chats are offered under the old folder's name, and its memory is never among them.
    func testRenamedProjectNamedNotTakenWithItsMemory() throws {
        folder("Projects/Akurat")
        let old = session(cwd: home + "/Projects/IsThatRight")
        write(".claude/projects/\(Cleaners.base(old.dir))/memory/a.md")
        let found = try candidates()
        XCTAssertTrue(found["chats_gone_project"]?.label.contains("~/Projects/IsThatRight") ?? false)
        XCTAssertFalse(paths(found["chats_gone_project"]).contains { $0.contains("/memory") })
    }

    func testSkippedTaskOffersNothing() throws {
        session(cwd: home + "/Projects/Gone")
        let run = try makeRun(config: "skip = clean.ai_chats_gone, clean.ai_chats_old\n")
        Cleaners.aiChatsGone(run)
        Cleaners.aiChatsOld(run)
        XCTAssertTrue(run.candidates.list.isEmpty)
        XCTAssertNil(run.aiChats)
    }

    /// A --pick key from an earlier check names the sessions it listed: one more session in the class makes it another key.
    func testKeyChangesWhenTheSessionsChange() throws {
        folder("Projects/Live")
        session(cwd: home + "/Projects/Live")
        let before = try XCTUnwrap(try candidates()["chats_old"]?.key)
        XCTAssertEqual(try candidates()["chats_old"]?.key, before)
        session(cwd: home + "/Projects/Live")
        XCTAssertNotEqual(try candidates()["chats_old"]?.key, before)
    }

    /// my-app is live and my_app is gone, both in one dir: only my_app's chats are offered as gone.
    func testLiveChatsInASharedDirAreNotGone() throws {
        folder("Projects/my-app")
        let live = session(cwd: home + "/Projects/my-app")
        let gone = session(cwd: home + "/Projects/my_app", dir: Cleaners.base(live.dir))
        let found = try candidates()
        XCTAssertEqual(paths(found["chats_gone_project"]), [gone.dir + "/" + gone.id + ".jsonl"])
        XCTAssertEqual(paths(found["chats_old"]), [live.dir + "/" + live.id + ".jsonl"])
    }
}
