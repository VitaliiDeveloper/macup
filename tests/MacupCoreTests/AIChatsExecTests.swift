@testable import MacupCore
import XCTest

/// The busy guard right before chat sessions go to the Trash: a session in use stays whole, the others still go.
final class AIChatsExecTests: AIChatsTestCase {
    let dir = "-Users-me-gone"

    /// `<id>.jsonl`, `<id>/subagents/a.jsonl` and `file-history/<id>/x`, all `days` old.
    func fullSession(_ id: String = uuid(), days: Double = 20) -> [String] {
        let paths = [projects + "/\(dir)/\(id).jsonl", projects + "/\(dir)/\(id)", home + "/.claude/file-history/\(id)"]
        write(paths[0])
        write(paths[1] + "/subagents/a.jsonl")
        write(paths[2] + "/x")
        paths.forEach { age($0, days: days) }
        return paths
    }

    func execute(_ paths: [String], run: Run? = nil) throws -> Run {
        let run = try run ?? makeRun(["clean"])
        run.register(task: "clean.ai_chats_gone", level: 3, label: "chats", kb: 1, kind: .trash, paths: paths.joined(separator: "\n"), manual: true, perPathBusy: true)
        Cleanup.execute(run, run.candidates.list.count - 1)
        return run
    }

    func testBusyByMtime() {
        let paths = fullSession()
        XCTAssertFalse(SessionBusy.busy(paths, open: [], now: Date()))
        write(paths[1] + "/subagents/b.jsonl")
        XCTAssertTrue(SessionBusy.busy(paths, open: [], now: Date()))
    }

    func testBusyByOpenFile() {
        let paths = fullSession()
        XCTAssertTrue(SessionBusy.busy(paths, open: SessionBusy.openPaths(["lsof", "n" + paths[1] + "/subagents/a.jsonl"]), now: Date()))
        XCTAssertTrue(SessionBusy.busy(paths, open: SessionBusy.openPaths(["lsof", "n" + paths[0]]), now: Date()))
        XCTAssertFalse(SessionBusy.busy(paths, open: SessionBusy.openPaths(["lsof", "n" + paths[1] + "x/a", "n/"]), now: Date()))
    }

    func testBusyWhenLsofUnknown() {
        XCTAssertTrue(SessionBusy.busy(fullSession(), open: nil, now: Date()))
    }

    func testSessionIDOfEachShape() {
        let id = Self.uuid()
        for path in ["/p/-d/\(id).jsonl", "/p/-d/\(id)", "/h/.claude/file-history/\(id)"] { XCTAssertEqual(SessionBusy.sessionID(of: path), id, path) }
        for path in ["/p/-d/memory", "/p/-d/\(id).json", "/p/-d/\(id)/x"] { XCTAssertNil(SessionBusy.sessionID(of: path), path) }
    }

    /// The `claude` of a session picked a minute ago started again: it stays, the others still go.
    func testExecuteKeepsARunningSession() throws {
        let running = fullSession(), idle = fullSession()
        liveSession(SessionBusy.sessionID(of: running[0]) ?? "")
        _ = try execute(running + idle)
        for path in running { XCTAssertTrue(exists(path), path) }
        for path in idle { XCTAssertFalse(exists(path), path) }
        write(".claude/sessions/broken.json", "{")
        let kept = fullSession()
        _ = try execute(kept)
        for path in kept { XCTAssertTrue(exists(path), path) }
    }

    /// Picked while idle, resumed before the confirmation: resuming touches only the transcript, and the whole session stays.
    func testExecuteSkipsTheWholeBusySession() throws {
        let resumed = fullSession(), idle = fullSession()
        write(resumed[0], "resumed")
        let run = try execute(resumed + idle)
        for path in resumed { XCTAssertTrue(exists(path), path) }
        for path in idle { XCTAssertFalse(exists(path), path) }
        XCTAssertTrue(exists(home + "/.Trash/\(Cleaners.base(idle[0]))"))
        XCTAssertTrue(exists(home + "/.Trash/\(Cleaners.base(idle[1]))/subagents/a.jsonl"))
        let printed = printed(run)
        XCTAssertFalse(printed.contains("nothing removed"), printed)
        XCTAssertFalse(printed.contains("could not remove"), printed)
        XCTAssertTrue(printed.contains("1 sessions kept"), printed)
        XCTAssertTrue(run.didClean)
    }

    func testExecuteWithOpenFileOrNoLsof() throws {
        let open = fullSession(), idle = fullSession()
        write("open-files", open[1] + "/subagents/a.jsonl\n")
        _ = try execute(open + idle)
        for path in open { XCTAssertTrue(exists(path), path) }
        XCTAssertFalse(exists(idle[0]))
        try FileManager.default.removeItem(atPath: home + "/bin/lsof")
        let run = try execute(open)
        for path in open { XCTAssertTrue(exists(path), path) }
        XCTAssertFalse(run.didClean)
        XCTAssertEqual(run.skipped.count, 1)
    }

    /// Anything that put a memory or instruction file in a session folder after the scan keeps the whole session.
    func testExecuteKeepsASessionHoldingMemory() throws {
        let odd = fullSession(), idle = fullSession()
        write(odd[1] + "/memory/a.md")
        age(odd[1], days: 20)
        _ = try execute(odd + idle)
        for path in odd { XCTAssertTrue(exists(path), path) }
        XCTAssertFalse(exists(idle[0]))
    }

    func testExecuteManyPaths() throws {
        let paths = (0..<1000).flatMap { _ in fullSession() }
        let started = Date()
        _ = try execute(paths)
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
        XCTAssertFalse(paths.contains(where: exists))
    }

    /// A session Claude.app shows again while the pick waited stays; unreadable records keep every session.
    func testExecuteRereadsClaudeAppRecords() throws {
        let shown = fullSession(), idle = fullSession()
        record(SessionBusy.sessionID(of: shown[0])!, archived: false, activeDaysAgo: 20)
        _ = try execute(shown + idle)
        for path in shown { XCTAssertTrue(exists(path), path) }
        XCTAssertFalse(exists(idle[0]))
        let other = fullSession()
        write(records + "/local_bad.json", "{")
        let run = try execute(other)
        for path in other { XCTAssertTrue(exists(path), path) }
        XCTAssertFalse(run.didClean)
    }

    /// What --json says became of the item: the app keeps the rows that were not cleaned whole.
    func testOutcomes() throws {
        func outcomes(_ run: Run) -> [Cleanup.Outcome] { run.outcomes.map(\.outcome) }
        let resumed = fullSession(), idle = fullSession()
        write(resumed[0], "resumed")
        let part = try execute(resumed + idle)
        XCTAssertEqual(outcomes(part), [.partial])
        XCTAssertEqual(part.freed, 0)
        XCTAssertEqual(part.candidates.list.last?.action, .trash)
        XCTAssertTrue(Cleanup.outcomesJSON(part).contains("\"result\":\"partial\""), Cleanup.outcomesJSON(part))
        XCTAssertEqual(outcomes(try execute(resumed)), [.skipped])
        XCTAssertEqual(outcomes(try execute(fullSession())), [.cleaned])
        let refused = try makeRun(["clean"])
        write("Documents/doc")
        refused.register(task: "clean.ai_tools", level: 1, label: "doc", kb: 1, kind: .rm, paths: home + "/Documents/doc")
        Cleanup.execute(refused, 0)
        XCTAssertEqual(outcomes(refused), [.failed])
        XCTAssertTrue(exists(home + "/Documents/doc"))
    }

    /// The keys no item has any more are told too.
    func testOutcomeOfAGoneKey() throws {
        let run = try makeRun(["clean", "--pick", "clean.nope:1"])
        Pick.keys(run)
        XCTAssertEqual(run.outcomes.map(\.key), ["clean.nope:1"])
        XCTAssertEqual(run.outcomes.map(\.outcome), [.gone])
    }
}
