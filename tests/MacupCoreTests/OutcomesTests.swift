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

    func testWhatMacOSRefusedInAFolderIsAFailure() throws {
        write("Library/Caches/App/locked/f")
        write("Library/Caches/App/free")
        chmod(home + "/Library/Caches/App/locked", 0o555)
        defer { chmod(home + "/Library/Caches/App/locked", 0o755) }
        let result = try cleaned(.empty, ["Library/Caches/App"])
        XCTAssertEqual(result.outcome?.outcome, .failed)
        XCTAssertEqual(result.errors, 1)
        XCTAssertFalse(exists(home + "/Library/Caches/App/free"))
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
}
