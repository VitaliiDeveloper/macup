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
                     invalidByteAfter prefix: String? = nil, executable: URL? = nil,
                     reason: Process.TerminationReason = .exit) throws -> (output: String, error: String) {
        let process = Process(), output = Pipe(), error = Pipe()
        process.executableURL = executable ?? binary
        process.arguments = arguments
        if let prefix {
            // Process takes Strings. Pass a raw 0xff byte through exec to test the actual argv boundary.
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-c", #"exec "$@" "$0"$'\xff'"#, prefix, binary.path] + arguments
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
        XCTAssertEqual(process.terminationReason, reason)
        XCTAssertEqual(process.terminationStatus, status)
        return (String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
                String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    }

    func testConsumedStorageKeepsAppsEventsAndHelpOrVersionOutput() throws {
        for option in ["--only", "--pick"] {
            let result = try cli(["apps", option, "storage", "--json", "--events"], status: 0)
            XCTAssertTrue(result.error.isEmpty)
            let events = try result.output.split(separator: "\n").map { try object(String($0)) }
            XCTAssertEqual(events.compactMap { $0["event"] as? String }, ["start", "part", "part", "result"])
            let final = try XCTUnwrap(events.last)
            XCTAssertEqual(final["schema"] as? Int, 1)
            XCTAssertEqual(final["mode"] as? String, "check")
            XCTAssertNil(final["storage"])
        }
        for command in ["help", "--version"] {
            let result = try cli(["--only", "storage", command, "--events"], status: 0)
            XCTAssertTrue(result.error.isEmpty)
            XCTAssertEqual(result.output, try cli([command], status: 0).output)
        }
    }

    func testConsumedTrashAndStorageKeepLegacyEventsInEitherOrder() throws {
        try stub("qlmanage", #"echo called > "$HOME/quicklook""#)
        for filters in [["--skip", "trash", "--only", "storage"], ["--only", "storage", "--skip", "trash"]] {
            let check = try cli(["check"] + filters + ["--json", "--events"], status: 2)
            XCTAssertTrue(check.error.isEmpty)
            let refusal = try object(check.output)
            XCTAssertEqual(refusal["event"] as? String, "refused")
            XCTAssertEqual(refusal["code"] as? String, "unknown_task")
        }
        for (first, second) in [("trash", "storage"), ("storage", "trash")] {
            let clean = try cli(["clean", "--only", "clean.quicklook", "--pick", first, "--pick", second, "--json", "--events"], status: 3)
            XCTAssertTrue(clean.error.isEmpty)
            let events = try clean.output.split(separator: "\n").map { try object(String($0)) }
            XCTAssertEqual(events.compactMap { $0["event"] as? String }, ["start", "part", "item", "item", "part", "result"])
            XCTAssertEqual(events.last?["schema"] as? Int, 1)
            XCTAssertEqual(events.last?["outcomes"] as? [[String: AnyHashable]],
                           [first, second].map { ["key": $0, "result": "gone", "kb": 0] })
            XCTAssertFalse(FileManager.default.fileExists(atPath: home + "/quicklook"))
        }
    }

    func testConsumedTrashAndStorageKeepMalformedArgumentRefusals() throws {
        for words in [["check", "--skip", "trash", "--only", "storage"],
                      ["clean", "--only", "clean.quicklook", "--pick", "storage", "--pick", "trash"]] {
            for suffix in [[], ["--wat"]] {
                let arguments = words + ["--json", "--events"] + suffix
                for result in [try cli(arguments + [""], status: 1), try cli(arguments, status: 1, invalidByteAfter: "")] {
                    XCTAssertTrue(result.error.isEmpty)
                    XCTAssertTrue(result.output.hasSuffix("\n"))
                    let refusal = try object(result.output)
                    XCTAssertEqual(refusal["event"] as? String, "refused")
                    XCTAssertEqual(refusal["code"] as? String, "bad_argument")
                }
            }
        }
    }

    private func checkRetention(_ arguments: [String], skip: String = "", keepsOld: Bool) throws {
        let env = try Env(["HOME": home])
        for directory in [env.confDir, env.logDir, env.stateDir, home + "/Apps"] {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        }
        try stub("curl", #"echo queried > "$HOME/query"; exit 1"#)
        try stub("find", #"exec /usr/bin/find "$@""#)
        let old = env.logDir + "/macup_old.md", schedule = env.logDir + "/schedule.log"
        let history = String(repeating: "previous\n", count: 1001)
        let log = String(repeating: "scheduled\n", count: 401)
        try "skip = \(skip)\n".write(toFile: env.conf, atomically: true, encoding: .utf8)
        try "keep".write(toFile: old, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: old)
        try history.write(toFile: env.history, atomically: true, encoding: .utf8)
        try log.write(toFile: schedule, atomically: true, encoding: .utf8)

        _ = try cli(arguments + ["--json"], status: 0)
        XCTAssertEqual(Files.isRegular(home + "/query"), arguments.first == "apps")
        XCTAssertEqual(Files.isRegular(old), keepsOld)
        let reports = try FileManager.default.contentsOfDirectory(atPath: env.logDir).filter { $0.hasSuffix(".md") }
        XCTAssertEqual(reports.count, keepsOld ? 2 : 1)
        XCTAssertEqual(try String(contentsOfFile: schedule, encoding: .utf8).split(separator: "\n").count, keepsOld ? 401 : 200)
        let rows = try String(contentsOfFile: env.history, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(rows.count, keepsOld ? 1002 : 501)
        let current = try XCTUnwrap(reports.first { $0 != "macup_old.md" })
        XCTAssertTrue(try XCTUnwrap(rows.last).hasSuffix(",app,\(env.logDir)/\(current)"))
    }

    func testAppsHonorsReportSkipAndStillQueriesSkippedApps() throws {
        try checkRetention(["apps", "--skip", "clean.reports"], skip: "update.apps", keepsOld: true)
    }

    func testAppsHonorsConfiguredCleanupGroupSkip() throws {
        try checkRetention(["apps", "--skip", "update.*"], skip: "clean.*", keepsOld: true)
    }

    func testAppsHonorsConfiguredReportSkip() throws {
        try checkRetention(["apps"], skip: "clean.reports", keepsOld: true)
    }

    func testCheckHonorsCleanupGroupSkip() throws {
        try checkRetention(["check", "--skip", "clean.*", "--only", "update.apps"], skip: "update.apps", keepsOld: true)
    }

    func testCheckHonorsConfiguredCleanupGroupSkip() throws {
        try checkRetention(["check", "--only", "clean.spm"], skip: "clean.*", keepsOld: true)
    }

    func testConfiguredReportSkipAppliesToClean() throws {
        try checkRetention(["clean", "--only", "clean.reports"], skip: "clean.reports", keepsOld: true)
    }

    func testOnlyStillTrimsReportsAndLogs() throws {
        try checkRetention(["check", "--only", "check.disk"], keepsOld: false)
    }

    func testAppsTrimsReportsAndLogsByDefault() throws {
        try checkRetention(["apps"], keepsOld: false)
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
        let invalid: [([String], String, [String], Int32, String)] = [
            (["check"], "--only", ["--wat"], 1, "bad_argument"),
            (["check"], "--only", ["unexpected"], 1, "bad_argument"),
            (["check"], "--only", ["--foo", "bar"], 1, "bad_argument"),
            (["check"], "--lang", ["unexpected"], 2, "bad_argument"),
            (["check"], "--only", ["--wat", "unexpected"], 1, "bad_argument"),
            (["check"], "--only", ["--skip", "bad"], 2, "unknown_task"),
            (["--wat"], "--skip", ["check"], 1, "bad_argument"),
            ([], "--level", ["--wat"], 2, "bad_argument"),
            ([], "--pick", ["--wat"], 1, "bad_argument"),
            (["apps"], "--skip", [], 2, "unknown_task"),
            (["apps"], "--lang", [], 2, "bad_argument"),
            (["apps"], "--only", ["--wat"], 1, "bad_argument"),
            (["help"], "--level", [], 2, "bad_argument"),
            ([], "--lang", ["-v"], 2, "bad_argument"),
            (["check"], "--only", ["--wat", "--help"], 1, "bad_argument"),
            (["check"], "--only", ["--wat", "--reports"], 1, "bad_argument"),
            (["clean", "--only", "clean.quicklook"], "--pick", ["--wat", "--help"], 1, "bad_argument"),
        ]
        for (prefix, option, suffix, status, code) in invalid {
            let tail = suffix + ["--json", "--events"]
            let separate = try cli(prefix + [option, "storage"] + tail, status: status)
            let joined = try cli(prefix + [option + "=storage"] + tail, status: status)
            XCTAssertEqual(separate.output, joined.output)
            XCTAssertTrue(separate.error.isEmpty)
            let refusal = try object(separate.output)
            XCTAssertEqual(refusal["event"] as? String, "refused")
            XCTAssertEqual(refusal["code"] as? String, code)
        }
        let malformed = try cli(["check", "--only", "storage", "--wat", "--json", "--events"], status: 1, invalidByteAfter: "")
        XCTAssertTrue(malformed.error.isEmpty)
        XCTAssertEqual(try object(malformed.output)["event"] as? String, "refused")
        try stub("qlmanage", #"echo called > "$HOME/quicklook""#)
        for pick in [["--pick", "storage"], ["--pick=storage"]] {
            let result = try cli(["clean", "--only", "clean.quicklook"] + pick + ["--json", "--events"], status: 3)
            let events = try result.output.split(separator: "\n").map { try object(String($0)) }
            XCTAssertTrue(result.error.isEmpty)
            XCTAssertEqual(events.compactMap { $0["event"] as? String }, ["start", "part", "item", "part", "result"])
            let item = try XCTUnwrap(events.first { $0["event"] as? String == "item" })
            XCTAssertEqual(item["state"] as? String, "done")
            XCTAssertEqual(item["key"] as? String, "storage")
            XCTAssertEqual(item["result"] as? String, "gone")
            let final = try XCTUnwrap(events.last)
            XCTAssertEqual(final["schema"] as? Int, 1)
            XCTAssertEqual(final["outcomes"] as? [[String: AnyHashable]], [["key": "storage", "result": "gone", "kb": 0]])
            XCTAssertEqual(final["freed_kb"] as? Int, 0)
            XCTAssertEqual(final["trashed_kb"] as? Int, 0)
            XCTAssertFalse(FileManager.default.fileExists(atPath: home + "/quicklook"))
        }
        for words in [["storage", "trash", "private-token"], ["check", "--only", "storage", "trash", "private-token"],
                      ["clean", "--pick", "storage", "--json", "trash", "private-token"],
                      ["--pick", "storage", "--token=private-token"],
                      ["apps", "--only", "storage", "trash", "private-token"],
                      ["apps", "--only", "storage", "--skip", "trash", "private-token"],
                      ["apps", "--skip", "trash", "--only", "storage", "--json", "private-token"],
                      ["check", "--skip", "trash", "--only", "storage", "", "private-token"],
                      ["check", "--skip", "trash", "--only", "storage", "private-token\u{FFFD}"],
                      ["--only", "storage", "--skip", "--token", "private-token"],
                      ["help", "--only", "storage", "/private-path"],
                      ["help", "--only", "storage", "--json", "scan", "/private-path"],
                      ["--only", "storage", "--version", "--file=/private-path"]] {
            let result = try cli(words + ["--events"], status: 2)
            XCTAssertTrue(result.output.isEmpty)
            XCTAssertFalse(result.error.isEmpty || result.error.contains("private-"))
        }
    }

    func testReviewDistinguishesInvalidBytesFromLiteralReplacementAndShowsSpaces() throws {
        let folder = home + "/Downloads", path = folder + "/replaced-�"
        for directory in [folder, home + "/.Trash"] {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
        let exclusion = try cli(diskCheck + ["--deep", "--exclude-dir"], status: 2, invalidByteAfter: folder + "/replaced-")
        XCTAssertEqual(try object(exclusion.output)["code"] as? String, "bad_argument")
        try FileManager.default.removeItem(atPath: path)
        let review = ["storage", "review", folder, "--file"]
        for file in [path, path + " "] { try Data("fixture".utf8).write(to: URL(fileURLWithPath: file)) }
        let invalid = try cli(["--json"] + review, status: 2, invalidByteAfter: folder + "/replaced-")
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

    func testOneOffAndCompletedMenuFinishScheduleRepairBeforeTermination() throws {
        let executable = URL(fileURLWithPath: home + "/bin/macup")
        try FileManager.default.copyItem(at: binary, to: executable)
        let plist = URL(fileURLWithPath: try Env(["HOME": home]).schedPlist)
        try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        let current = "<array><string>\(Schedule.escaped(executable.path))</string></array>"
        for (arguments, signal) in [(["version"], SIGTERM), (["help"], SIGINT), ([], SIGTERM)] {
            try current.replacingOccurrences(of: "<array>", with: Schedule.bashArray).write(to: plist, atomically: true, encoding: .utf8)
            try stub("launchctl", """
                echo "$1" >> "$HOME/calls"
                if [ "$1" = bootout ]; then
                    kill -\(signal) "$PPID"
                    /bin/sleep 0.1
                fi
                """)
            _ = try cli(arguments, status: signal, executable: executable, reason: .uncaughtSignal)
            XCTAssertEqual(try String(contentsOfFile: home + "/calls", encoding: .utf8), "bootout\nbootstrap\n", "\(arguments)")
            XCTAssertEqual(try String(contentsOf: plist, encoding: .utf8), current)
            try FileManager.default.removeItem(atPath: home + "/calls")
        }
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
