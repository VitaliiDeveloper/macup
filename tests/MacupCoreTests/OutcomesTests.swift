@testable import MacupCore
import XCTest

/// What a clean says became of an item: never "cleaned" while something it was to take is still there.
final class OutcomesTests: AIChatsTestCase {
    func cleaned(_ kind: Candidate.Kind, _ paths: [String]) throws -> (outcome: Cleanup.ItemOutcome?, errors: Int) {
        let run = try makeRun(["clean"])
        run.register(task: "clean.test", level: 1, label: "Test", kb: 8192, kind: kind, paths: paths.map { home + "/" + $0 }.joined(separator: "\n"))
        Cleanup.execute(run, 0)
        return (run.outcomes.first, run.out.errors)
    }

    /// The Trash keeps what macup never deletes (Backups, databases): normal, so no failure and no exit status for it.
    func testProtectedNamesLeftInAFolderArePartial() throws {
        write(".Trash/thing/a", String(repeating: "x", count: 4096))
        write(".Trash/Backups/b")
        let result = try cleaned(.empty, [".Trash"])
        XCTAssertEqual(result.outcome?.outcome, .partial)
        XCTAssertEqual(result.outcome?.reason, .outside)
        XCTAssertEqual(result.errors, 0)
        XCTAssertFalse(exists(home + "/.Trash/thing"))
        XCTAssertTrue(exists(home + "/.Trash/Backups/b"))
    }

    /// A root-owned file in the Trash stays every run: partial, what went still counts, and no failed step for it.
    func testWhatMacOSRefusedInAFolderIsPartialAndCountsWhatWent() throws {
        write("Library/Caches/App/locked/f")
        write("Library/Caches/App/free", String(repeating: "x", count: 8192))
        chmod(home + "/Library/Caches/App/locked", 0o555)
        defer { chmod(home + "/Library/Caches/App/locked", 0o755) }
        let run = try makeRun(["clean"])
        run.register(task: "clean.test", level: 1, label: "Test", kb: 8192, kind: .empty, paths: home + "/Library/Caches/App")
        let null = open("/dev/null", O_WRONLY)
        defer { close(null) }
        run.events = Events(fd: null)
        Cleanup.execute(run, 0)
        let outcome = run.outcomes.first
        XCTAssertTrue(outcome?.detail.contains("Permission denied") ?? false, outcome?.detail ?? "")
        XCTAssertEqual(outcome?.outcome, .partial)
        XCTAssertEqual(outcome?.reason, .notAllowed)
        XCTAssertEqual(outcome?.kb, 8)
        XCTAssertEqual(run.freed, 8)
        XCTAssertTrue(run.didClean)
        XCTAssertEqual(run.out.errors, 0)
        XCTAssertFalse(exists(home + "/Library/Caches/App/free"))
        XCTAssertTrue(exists(home + "/Library/Caches/App/locked/f"))
    }

    func testDeniedTrashCreationReportsTheErrorAndKeepsTheSource() throws {
        let run = try makeRun(["clean"])
        let source = home + "/Library/Caches/item"
        write(source)
        write(run.log.raw, "")
        run.register(task: "clean.test", level: 1, label: "Test", kb: 4, kind: .trash, paths: source)
        let null = open("/dev/null", O_WRONLY)
        defer { close(null) }
        run.events = Events(fd: null)
        XCTAssertEqual(chmod(home, 0o555), 0)
        defer { chmod(home, 0o700) }

        Cleanup.execute(run, 0)

        let outcome = try XCTUnwrap(run.outcomes.first)
        XCTAssertEqual(outcome.outcome, .failed)
        XCTAssertEqual(outcome.reason, .notAllowed)
        XCTAssertTrue(outcome.detail.contains(".Trash: Permission denied"), outcome.detail)
        XCTAssertEqual(run.trashed, 0)
        XCTAssertTrue(exists(source))
    }

    func testPathsPartlyRefusedArePartial() throws {
        write("Library/Caches/App/a", String(repeating: "x", count: 4096))
        write("Library/Caches/x.sqlite")
        let result = try cleaned(.rm, ["Library/Caches/App", "Library/Caches/x.sqlite"])
        XCTAssertEqual(result.outcome?.outcome, .partial)
        XCTAssertEqual(result.outcome?.reason, .outside)
        XCTAssertEqual(result.errors, 0)
        XCTAssertFalse(exists(home + "/Library/Caches/App"))
        XCTAssertTrue(exists(home + "/Library/Caches/x.sqlite"))
    }

    /// Data of a deleted app that went to the Trash only in part is partial; none of it moved is a failure.
    func testDataOfADeletedAppMovedInPartIsPartial() throws {
        func picked(allowed: [String]) throws -> (status: Int32, outcome: Cleanup.ItemOutcome?) {
            write("Library/Application Support/Gone/a", String(repeating: "x", count: 4096))
            write("Library/Caches/com.gone.app/b")
            let run = try makeRun(["clean"])
            let state = Leftovers.state(run)
            state.data = [Leftovers.AppData(vendor: "com.gone", name: "Gone", paths: home + "/Library/Application Support/Gone\n" + home + "/Library/Caches/com.gone.app")]
            state.allow = allowed.map { home + "/" + $0 }.joined(separator: "\n") + "\n"
            let status = Leftovers.removeData(run, 0).status
            write("Library/Application Support/Gone/a", String(repeating: "x", count: 4096))
            run.register(task: "clean.orphan_data", level: 3, label: "Gone", kb: 8, kind: .cmd, paths: "odata:0", manual: true)
            Cleanup.execute(run, 0)
            return (status, run.outcomes.first)
        }
        let part = try picked(allowed: ["Library/Application Support/Gone"])
        XCTAssertEqual(part.status, Cleanup.partly)
        XCTAssertEqual(part.outcome?.outcome, .partial)
        XCTAssertGreaterThan(part.outcome?.kb ?? 0, 0)
        let none = try picked(allowed: [])
        XCTAssertEqual(none.status, 1)
        XCTAssertEqual(none.outcome?.outcome, .failed)
    }

    /// 2 means skipped and 3 partly done only when macup says so: a tool's own 2 or 3 is a failure.
    func testAToolsOwnExitStatusIsNeverSkippedOrPartial() throws {
        write("bin/npm", "#!/bin/bash\nexit 2\n")
        chmod(home + "/bin/npm", 0o755)
        write("bin/pip3", "#!/bin/bash\nexit 3\n")
        chmod(home + "/bin/pip3", 0o755)
        let run = try makeRun(["clean"])
        XCTAssertEqual(Cleanup.runKey(run, "npm").status, 1)
        XCTAssertEqual(Cleanup.runKey(run, "pip").status, 1)
    }
}
