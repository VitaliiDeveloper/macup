@testable import MacupCore
import XCTest

extension EventsTests {
    private var diskCheck: [String] { ["check", "--only", "check.disk", "--skip", "clean.reports", "--json", "--events"] }
    private var binary: URL { Bundle(for: EventsTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("macup") }

    private func stub(_ name: String, _ script: String) throws {
        let path = home + "/bin/" + name
        try ("#!/bin/sh\n" + script + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        XCTAssertEqual(chmod(path, 0o700), 0)
    }

    private func cli(_ arguments: [String], status: Int32, interruptWait: Bool = false, badTemp: Bool = false,
                     invalidPath: Bool = false) throws -> (output: String, error: String) {
        let process = Process(), output = Pipe(), error = Pipe()
        process.executableURL = binary
        process.arguments = arguments
        if invalidPath {
            // Process takes Strings. Pass a raw 0xff byte through exec to test the actual argv boundary.
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-c", #"exec "$@" "$HOME/Downloads/replaced-"$'\xff'"#, "fixture", binary.path] + arguments
        }
        process.environment = ["HOME": home, "TMPDIR": badTemp ? home + "/missing" : home, "PATH": home + "/bin",
                               "MACUP_PATH": "keep", "MACUP_APPS": home + "/Apps", "MACUP_SYSLIB": home + "/SystemLibrary", "MACUP_BY": "app"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = error
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        if interruptWait {
            let log = home + "/Library/Logs/macup"
            for _ in 0..<200 where process.isRunning && !FileManager.default.fileExists(atPath: log) { usleep(10_000) }
            usleep(100_000)
            if process.isRunning { process.terminate() }
        }
        if finished.wait(timeout: .now() + 3) == .timedOut {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            XCTFail("macup did not exit while the fixture held the lock")
        }
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, status)
        return (String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
                String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    }

    func testStorageAsLegacyOptionValueKeepsRefusedEvents() throws {
        for option in ["--only", "--skip", "--enable", "--lang", "--level"] {
            let separate = try cli(["check", option, "storage", "--json", "--events"], status: 2)
            let joined = try cli(["check", option + "=storage", "--json", "--events"], status: 2)
            XCTAssertEqual(separate.output, joined.output, option)
            XCTAssertTrue(separate.error.isEmpty)
            let line = try object(joined.output)
            XCTAssertEqual(line["event"] as? String, "refused")
            XCTAssertEqual(line["code"] as? String, ["--level", "--lang"].contains(option) ? "bad_argument" : "unknown_task")
        }
        for prefix in [["check", "--yes"], ["clean", "--pick", "missing"]] {
            for option in ["--only", "--level"] {
                let separate = try cli(prefix + [option, "storage", "--json", "--events"], status: 2)
                let joined = try cli(prefix + [option + "=storage", "--json", "--events"], status: 2)
                XCTAssertEqual(separate.output, joined.output)
                XCTAssertEqual(try object(joined.output)["event"] as? String, "refused")
            }
        }
        for words in [["storage", "trash", "private-token"], ["check", "--only", "storage", "trash", "private-token"]] {
            let result = try cli(words + ["--events"], status: 2)
            XCTAssertTrue(result.output.isEmpty)
            XCTAssertFalse(result.error.isEmpty || result.error.contains("private-token"))
        }
    }

    func testReviewDistinguishesInvalidBytesFromLiteralReplacementAndShowsSpaces() throws {
        let folder = home + "/Downloads", path = folder + "/replaced-�"
        for directory in [folder, home + "/.Trash"] {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
        let exclusion = try cli(diskCheck + ["--deep", "--exclude-dir"], status: 2, invalidPath: true)
        XCTAssertEqual(try object(exclusion.output)["code"] as? String, "bad_argument")
        try FileManager.default.removeItem(atPath: path)
        let review = ["storage", "review", folder, "--file"]
        for file in [path, path + " "] { try Data("fixture".utf8).write(to: URL(fileURLWithPath: file)) }
        let invalid = try cli(["--json"] + review, status: 2, invalidPath: true)
        XCTAssertTrue(invalid.output.isEmpty)
        let valid = try cli(review + [path, "--file", path + " "], status: 0)
        XCTAssertTrue(valid.output.contains("\"\(path)\"\n") && valid.output.contains("\"\(path) \"\n"))
    }

    private func assertStopped(_ output: String) throws {
        let line = try object(output)
        XCTAssertEqual(line["event"] as? String, "stopped")
        XCTAssertEqual(line["free_kb"] as? Int, 0)
        XCTAssertEqual((line["outcomes"] as? [Any])?.count, 0)
    }

    func testInterruptDuringYoungLockWaitLeavesTheOtherLockAlone() throws {
        let lock = try Env(["HOME": home]).stateDir + "/lock"
        try FileManager.default.createDirectory(atPath: lock, withIntermediateDirectories: true)
        try assertStopped(cli(diskCheck, status: 130, interruptWait: true).output)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: lock), [])
        let busy = try cli(diskCheck, status: 1)
        XCTAssertEqual(try object(busy.output)["code"] as? String, "busy")
    }

    func testInterruptDuringStaleTakeoverDoesNotNeedTheOtherRunToUnlock() throws {
        let state = try Env(["HOME": home]).stateDir, lock = state + "/lock"
        try FileManager.default.createDirectory(atPath: lock, withIntermediateDirectories: true)
        try "999999\n".write(toFile: lock + "/pid", atomically: false, encoding: .utf8)
        let held = open(state + "/lock.take", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        defer { close(held) }
        XCTAssertEqual(flock(held, LOCK_EX | LOCK_NB), 0)
        let stopped = try cli(diskCheck, status: 130, interruptWait: true, badTemp: true)
        XCTAssertEqual(try String(contentsOfFile: lock + "/pid", encoding: .utf8), "999999\n")
        try assertStopped(stopped.output)
        XCTAssertEqual(flock(held, LOCK_UN), 0)
        let failed = try cli(diskCheck, status: 1, badTemp: true)
        XCTAssertEqual(try object(failed.output)["code"] as? String, "no_temp")
        XCTAssertFalse(FileManager.default.fileExists(atPath: lock))
    }

    func testUnavailableTakeoverFileLeavesTheStaleLockAlone() throws {
        let state = try Env(["HOME": home]).stateDir
        for name in ["lock", "lock.take"] {
            try FileManager.default.createDirectory(atPath: state + "/" + name, withIntermediateDirectories: true)
        }
        let pid = state + "/lock/pid"
        try "999999\n".write(toFile: pid, atomically: false, encoding: .utf8)
        let refused = try cli(diskCheck, status: 1)
        XCTAssertEqual(try object(refused.output)["code"] as? String, "busy")
        XCTAssertEqual(try String(contentsOfFile: pid, encoding: .utf8), "999999\n")
    }

    func testInterruptDuringScheduleRepairWaitsForBootstrapRetry() throws {
        let plist = URL(fileURLWithPath: try Env(["HOME": home]).schedPlist)
        try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        let current = "<array><string>\(Schedule.escaped(binary.path))</string></array>"
        try current.replacingOccurrences(of: "<array>", with: Schedule.bashArray).write(to: plist, atomically: true, encoding: .utf8)
        try stub("ps", #"echo stopping-tools >> "$HOME/calls""#)
        try stub("launchctl", """
            case "$1" in
                bootout)
                    echo bootout >> "$HOME/calls"
                    kill -TERM "$PPID"
                    /bin/sleep 0.2 ;;
                bootstrap)
                    if [ ! -f "$HOME/retry" ]; then
                        echo failed >> "$HOME/calls"
                        : > "$HOME/retry"
                        exit 1
                    fi
                    echo bootstrap >> "$HOME/calls" ;;
                *) echo "$1" >> "$HOME/calls"; exit 1 ;;
            esac
            """)
        try assertStopped(cli(diskCheck, status: 130).output)
        XCTAssertEqual(try String(contentsOfFile: home + "/calls", encoding: .utf8), "bootout\nfailed\nbootstrap\n")
        XCTAssertEqual(try String(contentsOf: plist, encoding: .utf8), current)
    }

    func testInterruptedRepairWarnsWhenEveryReloadFails() throws {
        let plist = URL(fileURLWithPath: try Env(["HOME": home]).schedPlist)
        try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        let legacy = Schedule.bashArray + "<string>\(Schedule.escaped(binary.path))</string></array>"
        try legacy.write(to: plist, atomically: true, encoding: .utf8)
        try stub("defaults", "exit 1")
        try stub("launchctl", """
            echo "$1" >> "$HOME/calls"
            [ "$1" = bootout ] || exit 1
            kill -TERM "$PPID"
            /bin/sleep 0.2
            """)
        let result = try cli(diskCheck + ["--lang", "en"], status: 130)
        try assertStopped(result.output)
        XCTAssertTrue(result.error.contains("launchd did not take the updated schedule"))
        XCTAssertEqual(try String(contentsOfFile: home + "/calls", encoding: .utf8), "bootout\nbootstrap\nbootstrap\nload\n")
    }

    func testInterruptDuringMissingScheduleWarning() throws {
        let plist = URL(fileURLWithPath: try Env(["HOME": home]).schedPlist)
        try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "<array><string>\(home)/gone</string></array>".write(to: plist, atomically: true, encoding: .utf8)
        try stub("defaults", "kill -TERM \"$PPID\"\nexec /bin/sleep 0.2")
        try assertStopped(cli(diskCheck, status: 130).output)
    }

    func testInterruptBeforeLanguageOrReportSetupWinsOverRefusal() throws {
        let lock = try Env(["HOME": home]).stateDir + "/lock"
        for tool in ["defaults", "find"] {
            try stub(tool, "kill -TERM \"$PPID\"\nexec /bin/sleep 0.2")
            let result = try cli(["check", "--only", "check.disk", "--events"], status: 130, badTemp: true)
            XCTAssertFalse(FileManager.default.fileExists(atPath: lock))
            try assertStopped(result.output)
            try FileManager.default.removeItem(atPath: home + "/bin/" + tool)
        }
    }
}
