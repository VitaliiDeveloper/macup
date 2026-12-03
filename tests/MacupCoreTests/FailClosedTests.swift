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
}
