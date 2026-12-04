@testable import MacupCore
import XCTest

/// A tool that could not answer keeps what it was asked about.
final class FailClosedTests: AIChatsTestCase {
    func tool(_ name: String, _ script: String) {
        write("bin/" + name, "#!/bin/bash\n" + script + "\n")
        chmod(home + "/bin/" + name, 0o755)
    }

    func testPgrepThatFailsCountsAsRunning() throws {
        tool("pgrep", "exit 3")
        XCTAssertTrue(Cleanup.running(try makeRun(), "anything"))
        tool("pgrep", "exit 1")
        XCTAssertFalse(Cleanup.running(try makeRun(), "anything"))
        XCTAssertFalse(Cleanup.running(try makeRun(), ""), "no pattern: nothing to wait for")
    }

    /// Edit backups go only once no transcript names their session: a project folder reached through a link, or one find
    /// cannot read, may hold it.
    func testEditBackupsOfAnUnseenTranscriptStay() throws {
        let kept = Self.uuid(), gone = Self.uuid()
        session(cwd: home + "/Projects/a")
        for id in [kept, gone] {
            write(".claude/file-history/\(id)/edit")
            age(home + "/.claude/file-history/\(id)", days: 10)
        }
        write("elsewhere/\(kept).jsonl", "{}\n")
        try FileManager.default.createSymbolicLink(atPath: projects + "/-linked", withDestinationPath: home + "/elsewhere")
        func backups() throws -> String {
            let run = try makeRun()
            Cleaners.aiTools(run)
            return run.candidates.list.filter { $0.label.hasPrefix("Claude Code edit backups") }.map(\.paths).joined()
        }
        XCTAssertEqual(try backups(), home + "/.claude/file-history/" + gone)
        folder(".claude/projects/-locked")
        chmod(projects + "/-locked", 0)
        defer { chmod(projects + "/-locked", 0o755) }
        XCTAssertEqual(try backups(), "", "a folder find could not read may hold any transcript")
    }

    /// With the apps not all seen, no vendor counts as gone and no folder as free: data of a deleted app is never offered.
    func testAppsFindCouldNotReadKeepEveryVendor() throws {
        folder("Apps/Locked")
        let run = try makeRun()
        let state = Leftovers.state(run)
        Leftovers.scanApps(run, state)
        XCTAssertFalse(Leftovers.vendorInstalled(state, "com.gone"))
        chmod(home + "/Apps/Locked", 0)
        defer { chmod(home + "/Apps/Locked", 0o755) }
        Leftovers.scanApps(run, state)
        XCTAssertTrue(Leftovers.vendorInstalled(state, "com.gone"))
        folder("Library/Application Support/Gone")
        XCTAssertTrue(Leftovers.held(run, state, Leftovers.Taken(apps: [], apple: []), home + "/Library/Application Support/Gone"))
    }
}
