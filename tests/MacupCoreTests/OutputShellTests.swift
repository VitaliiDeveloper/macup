@testable import MacupCore
import XCTest

final class OutputShellTests: XCTestCase {
    var dir = ""

    override func setUpWithError() throws {
        dir = NSTemporaryDirectory() + "macup-out-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: dir) }

    func env(_ extra: [String: String] = [:]) throws -> Env {
        var vars = ["HOME": dir, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "MACUP_PATH": "keep", "TMPDIR": dir]
        for (key, value) in extra { vars[key] = value }
        return try Env(vars)
    }

    /// Calls through Output give the terminal lines, report and --json items core.sh's output functions of 2.9 gave.
    /// The escapes 2.9's core.sh used: the expected texts below are built from Colors.on, so its bytes are pinned here.
    func testColorEscapes() {
        let on = Colors.on
        XCTAssertEqual([on.bold, on.green, on.yellow, on.red, on.cyan, on.dim, on.reset, on.cl],
                       ["\u{1B}[1m", "\u{1B}[32m", "\u{1B}[33m", "\u{1B}[31m", "\u{1B}[36m", "\u{1B}[2m", "\u{1B}[0m", "\r\u{1B}[K"])
        let off = Colors.off
        XCTAssertEqual([off.bold, off.green, off.yellow, off.red, off.cyan, off.dim, off.reset, off.cl], ["", "", "", "", "", "", "", ""])
    }

    func testLinesReportAndItems() throws {
        let script: [(String, [String])] = [
            ("section", ["System"]), ("ok", ["Disk: %s free of %s (%s%%)", "10 GB", "100 GB", "10"]), ("sub", ["a line under it"]),
            ("section", ["Empty section"]), ("section", ["Updates"]), ("warn", ["%s: stopped after %s minutes", "brew", "60"]),
            ("mdonly", ["only in the report"]), ("info", ["plain %s\n\n", "text"]), ("err", ["failed %d", "3"]), ("fail", ["no args"]),
        ]
        for colors in [Colors.off, Colors.on] {
            let body = dir + "/body", outFile = dir + "/out"
            FileManager.default.createFile(atPath: body, contents: nil)
            FileManager.default.createFile(atPath: outFile, contents: nil)
            let fd = open(outFile, O_WRONLY | O_APPEND)
            let output = Output(i18n: I18n(lang: .en, translations: [:]), colors: colors, fd: fd)
            output.body = FileHandle(forWritingAtPath: body)
            output.json = true
            for (call, arguments) in script {
                switch call {
                case "section": output.beginSection(arguments[0])
                case "ok": output.ok(arguments[0], args: Array(arguments.dropFirst()))
                case "info": output.info(arguments[0], args: Array(arguments.dropFirst()))
                case "warn": output.warn(arguments[0], args: Array(arguments.dropFirst()))
                case "fail": output.fail(arguments[0], args: Array(arguments.dropFirst()))
                case "err": output.err(arguments[0], args: Array(arguments.dropFirst()))
                case "sub": output.sub(arguments[0])
                default: output.mdonly(arguments[0])
                }
            }
            close(fd)
            let swiftOut = try String(contentsOfFile: outFile, encoding: .utf8), swiftBody = try String(contentsOfFile: body, encoding: .utf8)
            let items = output.items.enumerated().map { "\($0.element.section)|\($0.element.kind)|\($0.element.text)|\($0.element.details.joined(separator: "^"))" }

            let (bold, green, yellow, red, cyan, dim, reset, cl) = (colors.bold, colors.green, colors.yellow, colors.red, colors.cyan, colors.dim, colors.reset, colors.cl)
            let terminal = """
                \(cl)
                \(bold)\(cyan)▸ System\(reset)
                \(cl)  \(green)✓\(reset) Disk: 10 GB free of 100 GB (10%)
                      \(dim)a line under it\(reset)
                \(cl)
                \(bold)\(cyan)▸ Updates\(reset)
                \(cl)  \(yellow)!\(reset) brew: stopped after 60 minutes
                \(cl)  \(dim)·\(reset) plain text
                \(cl)  \(red)✗\(reset) failed 3
                \(cl)  \(red)✗\(reset) no args

                """
            let report = """

                ## System

                - ✅ Disk: 10 GB free of 100 GB (10%)
                    - a line under it

                ## Updates

                - ⚠️ brew: stopped after 60 minutes
                    - only in the report
                - plain text
                - ❌ failed 3
                - ❌ no args

                """
            let state = """
                System|ok|Disk: 10 GB free of 100 GB (10%)|a line under it
                Updates|warn|brew: stopped after 60 minutes|only in the report
                Updates|info|plain text|
                Updates|fail|failed 3|
                Updates|fail|no args|
                3|1
                """
            XCTAssertEqual(swiftOut, terminal, "terminal lines, colours \(colors == .on)")
            XCTAssertEqual(swiftBody, report, "report")
            XCTAssertEqual(items.joined(separator: "\n") + "\n\(output.warnings.count)|\(output.errors)", state, "--json items, warnings, errors")
        }
    }

    func testStepOnlyOnATerminal() throws {
        let path = dir + "/o"
        FileManager.default.createFile(atPath: path, contents: nil)
        let fd = open(path, O_WRONLY)
        let output = Output(i18n: I18n(lang: .en, translations: [:]), colors: .on, fd: fd)
        output.step("Updating %s", "brew")
        close(fd)
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "", "a file is not a terminal")
    }

    func testWhichAndHaveFollowPath() throws {
        let bin = dir + "/bin"
        try FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: bin + "/brew", contents: Data("#!/bin/sh\necho fake\n".utf8), attributes: [.posixPermissions: 0o755])
        FileManager.default.createFile(atPath: bin + "/notexec", contents: Data(), attributes: [.posixPermissions: 0o644])
        let sh = Shell(env: try env(["PATH": "\(bin):/usr/bin:/bin"]))
        XCTAssertEqual(sh.which("brew"), bin + "/brew", "the fake comes first")
        XCTAssertNil(sh.which("notexec"))
        XCTAssertTrue(sh.have("ls"))
        XCTAssertFalse(sh.have("macup-no-such-tool"))
        XCTAssertEqual(sh.capture(["brew"]).output, "fake\n")
        XCTAssertEqual(Shell(env: try env(["PATH": "/usr/bin:/bin", "MACUP_PATH": ""])).vars["PATH"]?.hasPrefix("/opt/homebrew/bin:"), true)
    }

    /// A tool gets only stdin, stdout and stderr: a helper it leaves running does not hold macup's pipe open.
    func testToolsGetNoOtherDescriptors() throws {
        let sh = Shell(env: try env())
        let t0 = Date()
        XCTAssertEqual(sh.capture(["/bin/sh", "-c", "sleep 4 >/dev/null 2>&1 </dev/null & echo hi"]).output, "hi\n")
        XCTAssertLessThan(Date().timeIntervalSince(t0), 2)
        let fds = sh.capture(["/bin/sh", "-c", "ls /dev/fd"]).output.split(separator: "\n").compactMap { Int($0.filter(\.isNumber)) }
        XCTAssertEqual(fds.filter { $0 > 4 }, [], "0–2, and what ls itself opens to list /dev/fd")
    }

    /// tl: a command past its time is stopped with what it started, and the status is 124.
    func testTlStopsTheCommandAndItsChildren() throws {
        let sh = Shell(env: try env())
        let pidFile = dir + "/child.pid"
        let t0 = Date()
        let rc = sh.tl(1, ["/bin/sh", "-c", "sleep 300 & echo $! >\(pidFile); wait"], stdin: .null, stdout: .null, stderr: .null)
        XCTAssertEqual(rc, 124)
        XCTAssertLessThan(Date().timeIntervalSince(t0), 8)
        usleep(300_000)
        let child = pid_t(try String(contentsOfFile: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))!
        XCTAssertNotEqual(kill(child, 0), 0, "the child of a stopped step is gone")
        XCTAssertEqual(sh.tl(5, ["/bin/sh", "-c", "exit 3"]), 3)
        XCTAssertEqual(sh.tl(0, ["/bin/sh", "-c", "exit 4"]), 4)
        XCTAssertEqual(sh.tl(5, ["macup-no-such-tool"], stderr: .null), 127)
    }

    /// A command that ignores SIGTERM gets SIGKILL 5 seconds later.
    func testTlKillsWhatIgnoresTerm() throws {
        let sh = Shell(env: try env())
        let t0 = Date()
        let rc = sh.tl(1, ["/bin/sh", "-c", "trap '' TERM; while :; do sleep 1; done"], stdin: .null, stdout: .null, stderr: .null)
        XCTAssertEqual(rc, 124)
        XCTAssertGreaterThan(Date().timeIntervalSince(t0), 5)
        XCTAssertLessThan(Date().timeIntervalSince(t0), 12)
    }

    /// A child that ignores SIGTERM and holds the capture's pipe: it gets SIGKILL too, though the tool itself has ended by then
    /// (a fake gh like this kept a scheduled check waiting for good).
    func testTimedCaptureKillsAChildThatIgnoresTerm() throws {
        let sh = Shell(env: try env()), pidFile = dir + "/child"
        let t0 = Date()
        let answer = sh.timedCapture(1, ["/bin/sh", "-c", "( trap '' TERM; exec sleep 42 ) & echo $! >\(pidFile); echo before; sleep 30"], stdin: .null)
        XCTAssertEqual(answer.status, 124)
        XCTAssertEqual(String(decoding: answer.data, as: UTF8.self), "before\n")
        XCTAssertLessThan(Date().timeIntervalSince(t0), 10)
        XCTAssertTrue(gone(try childPID(pidFile)), "the child is killed before tl returns")
        // the step path (`run`) too: macup could exit before a later SIGKILL
        XCTAssertEqual(sh.tl(1, ["/bin/sh", "-c", "( trap '' TERM; exec sleep 42 ) & echo $! >\(pidFile); sleep 30"], stdin: .null, stdout: .null, stderr: .null), 124)
        XCTAssertTrue(gone(try childPID(pidFile)))
    }

    /// A setuid child (sudo, here top) is stopped too: it takes macup's signals, though macup may not read all about it.
    func testTimedCaptureStopsASetuidChild() throws {
        var info = stat()
        guard stat("/usr/bin/top", &info) == 0, info.st_mode & S_ISUID != 0 else { throw XCTSkip("/usr/bin/top is not setuid here") }
        let sh = Shell(env: try env()), pidFile = dir + "/child"
        XCTAssertEqual(sh.timedCapture(1, ["/bin/sh", "-c", "/usr/bin/top -l 60 -s 1 >/dev/null & echo $! >\(pidFile); sleep 30"], stdin: .null).status, 124)
        XCTAssertTrue(gone(try childPID(pidFile)))
    }

    /// A timed tool that ends and leaves something running on its pipe: what it wrote comes back 5 seconds later at most.
    func testTimedCaptureDoesNotWaitForWhatTheToolLeftRunning() throws {
        let sh = Shell(env: try env()), pidFile = dir + "/child"
        let t0 = Date()
        let answer = sh.timedCapture(30, ["/bin/sh", "-c", "sleep 9 & echo $! >\(pidFile); echo done"], stdin: .null)
        defer { if let pid = try? childPID(pidFile) { kill(pid, SIGKILL) } }
        XCTAssertEqual(answer.status, 0)
        XCTAssertEqual(String(decoding: answer.data, as: UTF8.self), "done\n")
        XCTAssertLessThan(Date().timeIntervalSince(t0), 8)
        XCTAssertEqual(sh.timedCapture(0, ["/bin/sh", "-c", "echo untimed; echo err >&2"], stdin: .null).data, Data("untimed\n".utf8))
        XCTAssertEqual(sh.timedCapture(5, ["/bin/sh", "-c", "echo out; echo err >&2"], stdin: .null, errorsToo: true).data, Data("out\nerr\n".utf8))
        XCTAssertEqual(sh.timedCapture(5, ["cat"], input: "fed").data, Data("fed".utf8))
    }

    private func childPID(_ file: String) throws -> pid_t {
        try XCTUnwrap(pid_t(try String(contentsOfFile: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    /// launchd reaps an orphan a moment after it ends.
    private func gone(_ pid: pid_t) -> Bool {
        for _ in 0..<40 where Shell.startTime(pid) != nil { usleep(50_000) }
        return Shell.startTime(pid) == nil
    }

    func testRunWritesTheCommandAndItsOutput() throws {
        let sh = Shell(env: try env())
        let log = RunLog(raw: dir + "/raw", stepSeconds: 60)
        let output = makeTestOutput()
        XCTAssertEqual(sh.run(["/bin/sh", "-c", "echo out; echo err >&2; exit 2"], log: log, output: output), 2)
        XCTAssertEqual(try String(contentsOfFile: dir + "/raw", encoding: .utf8), "$ /bin/sh -c echo out; echo err >&2; exit 2\nout\nerr\n")
        let short = RunLog(raw: dir + "/raw2", stepSeconds: 1)
        XCTAssertEqual(sh.run(["/bin/sleep", "30"], log: short, output: output), 124)
        XCTAssertEqual(try String(contentsOfFile: dir + "/raw2", encoding: .utf8), "$ /bin/sleep 30\nTerminated: 15\nmacup: stopped after 0 minutes: /bin/sleep 30\n",
                       "bash, waiting for the stopped step, says how it ended")
        XCTAssertEqual(output.warnings, ["/bin/sleep: stopped after 0 minutes without finishing (step_timeout_minutes in ~/.config/macup/config)"])
    }

    func testLock() throws {
        let state = dir + "/state"
        try FileManager.default.createDirectory(atPath: state, withIntermediateDirectories: true)
        guard case .acquired(let lock) = RunLock.acquire(stateDir: state) else { return XCTFail("free lock") }
        XCTAssertTrue(lock.held)
        XCTAssertEqual(try String(contentsOfFile: state + "/lock/pid", encoding: .utf8), "\(getpid())\n")
        guard case .busy(let pid) = RunLock.acquire(stateDir: state) else { return XCTFail("held lock") }
        XCTAssertEqual(pid, "\(getpid())")
        lock.release()
        XCTAssertFalse(FileManager.default.fileExists(atPath: state + "/lock"))
        // a lock left by a run that was killed
        try FileManager.default.createDirectory(atPath: state + "/lock", withIntermediateDirectories: true)
        try "999999\n".write(toFile: state + "/lock/pid", atomically: true, encoding: .utf8)
        guard case .acquired(let again) = RunLock.acquire(stateDir: state, pid: 4242) else { return XCTFail("stale lock") }
        XCTAssertEqual(try String(contentsOfFile: state + "/lock/pid", encoding: .utf8), "4242\n")
        again.release()
    }

    func testTheReportsTemporaryFilesAreNeverWrittenThroughASymlink() throws {
        let target = dir + "/target", link = dir + "/raw"
        FileManager.default.createFile(atPath: target, contents: Data("mine\n".utf8))
        XCTAssertEqual(symlink(target, link), 0)
        RunLog(raw: link, stepSeconds: 60).append("planted\n")
        let shell = Shell(env: try env(["PATH": "/usr/bin:/bin"]))
        _ = shell.tl(0, ["echo", "planted"], stdout: .file(link))
        _ = shell.tl(0, ["no-such-tool-here"], stderr: .file(link))
        XCTAssertEqual(try String(contentsOfFile: target, encoding: .utf8), "mine\n")
        let own = dir + "/own"
        RunLog(raw: own, stepSeconds: 60).append("one\n")
        _ = shell.tl(0, ["echo", "two"], stdout: .file(own))
        XCTAssertEqual(try String(contentsOfFile: own, encoding: .utf8), "one\ntwo\n", "a file of its own is still appended to")
    }

    /// Runs that all found the same stale lock: one takes it over, and none removes the lock the winner just made.
    func testAStaleLockIsTakenOverByOneRun() throws {
        let state = dir + "/stale"
        try FileManager.default.createDirectory(atPath: state, withIntermediateDirectories: true)
        for round in 0..<200 {
            try FileManager.default.createDirectory(atPath: state + "/lock", withIntermediateDirectories: true)
            try "999999\n".write(toFile: state + "/lock/pid", atomically: true, encoding: .utf8)
            utimes(state + "/lock", [timeval(tv_sec: time(nil) - 60, tv_usec: 0), timeval(tv_sec: time(nil) - 60, tv_usec: 0)])
            let count = NSLock()
            var won = 0
            DispatchQueue.concurrentPerform(iterations: 8) { _ in
                if case .acquired = RunLock.acquire(stateDir: state) { count.lock(); won += 1; count.unlock() }
            }
            XCTAssertEqual(won, 1, "round \(round)")
            if won != 1 { break }
            try FileManager.default.removeItem(atPath: state + "/lock")
        }
    }

    /// A lock folder dated in the future (a clock that was wrong) is not young forever.
    func testALockFromTheFutureIsNotYoung() throws {
        let state = dir + "/future"
        try FileManager.default.createDirectory(atPath: state + "/lock", withIntermediateDirectories: true)
        let later = timeval(tv_sec: time(nil) + 86400, tv_usec: 0)
        utimes(state + "/lock", [later, later])
        guard case .acquired(let lock) = RunLock.acquire(stateDir: state) else { return XCTFail("a lock with no pid from the future") }
        lock.release()
    }

    func testALockWhosePidIsNotWrittenYetIsHeld() throws {
        let state = dir + "/state"
        try FileManager.default.createDirectory(atPath: state + "/lock", withIntermediateDirectories: true)
        guard case .busy = RunLock.acquire(stateDir: state) else { return XCTFail("a run that has just made the lock holds it") }
        FileManager.default.createFile(atPath: state + "/lock/pid", contents: nil)
        guard case .busy = RunLock.acquire(stateDir: state) else { return XCTFail("an empty pid file of a moment ago") }
        var old = [timeval(tv_sec: time(nil) - 60, tv_usec: 0), timeval(tv_sec: time(nil) - 60, tv_usec: 0)]
        XCTAssertEqual(utimes(state + "/lock", &old), 0)
        guard case .acquired(let lock) = RunLock.acquire(stateDir: state, pid: 4242) else { return XCTFail("a pid that never came is a broken lock") }
        XCTAssertEqual(try String(contentsOfFile: state + "/lock/pid", encoding: .utf8), "4242\n")
        lock.release()
    }

    func testTidyLeavesReportsAndLongLogsBehindLinkedDirectories() throws {
        let files = FileManager.default
        let contents = String(repeating: "line\n", count: 1001)
        for component in ["Library", "Library/Logs", "Library/Logs/macup", "Library/Application Support", "Library/Application Support/macup"] {
            let environment = try env(["HOME": dir + "/" + UUID().uuidString])
            let link = environment.home + "/" + component
            let target = environment.home + "/independent"
            try files.createDirectory(atPath: Measure.parent(link), withIntermediateDirectories: true)
            try files.createDirectory(atPath: target, withIntermediateDirectories: true)
            try files.createSymbolicLink(atPath: link, withDestinationPath: target)
            let logs = environment.logDir
            for folder in [logs, environment.stateDir] where !files.fileExists(atPath: folder) {
                try files.createDirectory(atPath: folder, withIntermediateDirectories: true)
            }
            let reports = ["macup_old.md", "macup_old.log", "macup_new.md", "macup_new.log"].map { logs + "/" + $0 }
            let schedule = logs + "/schedule.log"
            for path in reports + [schedule, environment.history] {
                try contents.write(toFile: path, atomically: false, encoding: .utf8)
                if path.contains("macup_old") { try files.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: path) }
            }
            var settings = Settings(config: Config(env: environment), env: environment, cliSkip: "", cliOnly: "", cliEnable: "", cliLevel: nil)
            settings.keepReports = 1
            Tidy.run(env: environment, settings: settings, shell: Shell(env: environment))
            for path in reports { XCTAssertEqual(files.fileExists(atPath: path), path.hasPrefix(link + "/"), component) }
            for (path, keep) in [(schedule, 200), (environment.history, 500)] {
                let expected = path.hasPrefix(link + "/") ? 1001 : keep
                XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").count, expected, component)
            }
            XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: link), target)
        }
    }

    func testTidyCountsOnlyRegularReportsAndPreservesUnrelatedFiles() throws {
        let files = FileManager.default
        try files.createDirectory(atPath: dir + "/physical", withIntermediateDirectories: false)
        try files.createSymbolicLink(atPath: dir + "/alias", withDestinationPath: dir + "/physical")
        let environment = try env(["HOME": dir + "/alias/home"])
        let log = environment.logDir
        try files.createDirectory(atPath: log + "/macup_z.md", withIntermediateDirectories: true)
        try files.createDirectory(atPath: environment.stateDir, withIntermediateDirectories: true)
        let control = log + "/notes.md"
        let kept = ["macup_z.log", "macup_y.log", "macup_x.log", "macup_c.md", "macup_c.log", "macup_recent.log", "schedule.log.tmp"]
        let removed = ["macup_a.md", "macup_b.md", "macup_b.log", "macup_old.md", "macup_orphan.log"]
        for name in kept + removed + ["notes.md"] {
            let path = log + "/" + name
            try "fixture".write(toFile: path, atomically: false, encoding: .utf8)
            if ["macup_old.md", "macup_orphan.log", "notes.md"].contains(name) {
                try files.setAttributes([.modificationDate: Date().addingTimeInterval(-31.5 * 86400)], ofItemAtPath: path)
            }
        }
        try files.setAttributes([.modificationDate: Date().addingTimeInterval(-30.5 * 86400)], ofItemAtPath: log + "/macup_recent.log")
        try files.createSymbolicLink(atPath: log + "/macup_y.md", withDestinationPath: control)
        try files.createSymbolicLink(atPath: log + "/macup_a.log", withDestinationPath: control)
        XCTAssertEqual(mkfifo(log + "/macup_x.md", 0o600), 0)
        try files.linkItem(atPath: control, toPath: log + "/macup_w.md")
        try files.createSymbolicLink(atPath: environment.history + ".tmp", withDestinationPath: control)
        var settings = Settings(config: Config(env: environment), env: environment, cliSkip: "", cliOnly: "check.disk", cliEnable: "", cliLevel: nil)
        settings.keepReports = 2
        Tidy.run(env: environment, settings: settings, shell: Shell(env: environment))
        let remaining = try files.contentsOfDirectory(atPath: log).sorted()
        XCTAssertEqual(remaining, (kept + ["macup_z.md", "macup_y.md", "macup_x.md", "macup_w.md", "macup_a.log", "notes.md"]).sorted())
        XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: environment.history + ".tmp"), control)
        XCTAssertEqual(try String(contentsOfFile: control, encoding: .utf8), "fixture")
    }

    func testReportNamesAndTidy() throws {
        let environment = try env()
        let log = environment.logDir
        try FileManager.default.createDirectory(atPath: log, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: environment.stateDir, withIntermediateDirectories: true)
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let path = Report.path(logDir: log, date: date, pid: 77)
        XCTAssertTrue(path.hasPrefix(log + "/macup_20") && path.hasSuffix(".md"))
        FileManager.default.createFile(atPath: path, contents: nil)
        XCTAssertEqual(Report.path(logDir: log, date: date, pid: 77), String(path.dropLast(3)) + "_77.md", "two runs in one second")
        unlink(path)
        let report = try XCTUnwrap(Report.create(env: environment))
        XCTAssertTrue(report.body.hasPrefix(dir + "/macup.") && FileManager.default.fileExists(atPath: report.body))
        XCTAssertEqual(report.raw, report.body + ".raw")

        for index in 10...40 { FileManager.default.createFile(atPath: "\(log)/macup_2026-01-01_00-00-\(index).md", contents: nil) }
        FileManager.default.createFile(atPath: "\(log)/macup_2026-01-01_00-00-10.log", contents: nil)
        try (1...1100).map(String.init).joined(separator: "\n").write(toFile: environment.history, atomically: true, encoding: .utf8)
        try (1...450).map { "\($0)\n" }.joined().write(toFile: log + "/schedule.log", atomically: true, encoding: .utf8)
        let settings = Settings(config: Config(path: environment.conf), env: environment, cliSkip: "", cliOnly: "", cliEnable: "", cliLevel: nil)
        Tidy.run(env: environment, settings: settings, shell: Shell(env: environment))
        let left = try FileManager.default.contentsOfDirectory(atPath: log).filter { $0.hasPrefix("macup_") }.sorted()
        XCTAssertEqual(left.count, 19, "keep_reports 20: this run's report makes the 20th")
        XCTAssertEqual(left.last, "macup_2026-01-01_00-00-40.md")
        XCTAssertFalse(left.contains("macup_2026-01-01_00-00-10.log"), "a removed report takes its old .log along")
        XCTAssertEqual(try String(contentsOfFile: environment.history, encoding: .utf8), (601...1100).map(String.init).joined(separator: "\n"))
        XCTAssertEqual(try String(contentsOfFile: log + "/schedule.log", encoding: .utf8), (251...450).map { "\($0)\n" }.joined())
        XCTAssertEqual(Tidy.lastLines(Data("a\nb\nc".utf8), 2), Data("b\nc".utf8))
        XCTAssertEqual(Tidy.lastLines(Data("a\nb\n".utf8), 5), Data("a\nb\n".utf8))
    }
}
