@testable import MacupCore
import XCTest

/// `--json --events` (docs/engine-data.md): the lines a run writes as it goes, and what they are made of.
final class EventsTests: XCTestCase {
    var home = ""

    override func setUpWithError() throws {
        home = (NSTemporaryDirectory() as NSString).resolvingSymlinksInPath + "/macup-events-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: home + "/bin", withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: home) }

    func object(_ line: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], line)
    }

    func makeRun(_ argv: [String], vars: [String: String] = [:]) throws -> Run {
        let env = try Env(["HOME": home, "PATH": "\(home)/bin:/usr/bin:/bin", "MACUP_PATH": "keep"].merging(vars) { $1 })
        let arguments = try Arguments.parse(argv)
        let settings = Settings(config: Config(env: env), env: env, cliSkip: arguments.cliSkip, cliOnly: arguments.cliOnly, cliEnable: arguments.cliEnable, cliLevel: arguments.level)
        let out = Output(i18n: I18n(lang: .en, translations: [:]), colors: .off, fd: open("/dev/null", O_WRONLY))
        return Run(env: env, arguments: arguments, settings: settings, shell: Shell(env: env), out: out, report: Report(path: home + "/report.md", body: home + "/body"),
                   lock: RunLock(dir: home + "/lock", held: false), started: Date(), previous: "")
    }

    /// The lines an Events writes, read back from a pipe.
    func lines(_ write: (Events) -> Void) -> [String] {
        var fds: [Int32] = [0, 0]
        pipe(&fds)
        let events = Events(fd: fds[1])
        write(events)
        close(fds[1])
        let data = FileHandle(fileDescriptor: fds[0], closeOnDealloc: true).readDataToEndOfFile()
        return String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    func testEventsTurnOnJSONAndQuiet() throws {
        let arguments = try Arguments.parse(["check", "--events"])
        XCTAssertTrue(arguments.events && arguments.json && arguments.quiet)
        XCTAssertFalse(try Arguments.parse(["check", "--json"]).events)
    }

    func testOneObjectPerLineAndOnlyOneLastLine() throws {
        let written = lines { events in
            events.send(#"{"event":"part","part":"mac","state":"started"}"#)
            XCTAssertTrue(events.end(#"{"event":"result","schema":1}"#))
            XCTAssertFalse(events.end(#"{"event":"stopped","free_kb":1,"outcomes":[]}"#), "a run has one last line")
            events.send(#"{"event":"part","part":"mac","state":"done"}"#)
        }
        XCTAssertEqual(written, [#"{"event":"part","part":"mac","state":"started"}"#, #"{"event":"result","schema":1}"#, ""])
    }

    func testRefusedNamesTheRunThatHoldsTheLock() throws {
        let busy = try object(Events.refused(code: "busy", message: "macup is already running", pid: "4242",
                                             holder: RunLock.About(mode: "clean", by: "terminal", started: "2026-12-03 14:02")))
        XCTAssertEqual(busy["event"] as? String, "refused")
        XCTAssertEqual(busy["code"] as? String, "busy")
        XCTAssertEqual(busy["message"] as? String, "macup is already running")
        let run = try XCTUnwrap(busy["run"] as? [String: Any])
        XCTAssertEqual(run["pid"] as? Int, 4242)
        XCTAssertEqual(run["mode"] as? String, "clean")
        XCTAssertEqual(run["by"] as? String, "terminal")
        XCTAssertEqual(run["started"] as? String, "2026-12-03 14:02")
        let older = try XCTUnwrap(try object(Events.refused(code: "busy", message: "m", pid: "17", holder: nil))["run"] as? [String: Any])
        XCTAssertEqual(older as NSDictionary, ["pid": 17, "mode": "", "by": "", "started": ""], "an older macup wrote no run file")
        let unknown = try object(Events.refused(code: "unknown_task", message: "Unknown task: \"x\\y\"", pid: nil, holder: nil))
        XCTAssertNil(unknown["run"])
        XCTAssertEqual(unknown["message"] as? String, "Unknown task: \"x\\y\"")
    }

    func testTheLockSaysWhoHoldsIt() throws {
        let state = home + "/state"
        try FileManager.default.createDirectory(atPath: state, withIntermediateDirectories: true)
        let about = RunLock.About(mode: "check+deep", by: "app", started: "2026-12-03 14:02")
        guard case .acquired(let lock) = RunLock.acquire(stateDir: state, about: about) else { return XCTFail("free lock") }
        XCTAssertEqual(RunLock.About.read(lock.dir), about)
        guard case .busy = RunLock.acquire(stateDir: state, about: about) else { return XCTFail("held lock") }
        lock.release()
        XCTAssertFalse(FileManager.default.fileExists(atPath: state + "/lock"))
        try FileManager.default.createDirectory(atPath: state + "/lock", withIntermediateDirectories: true)
        XCTAssertNil(RunLock.About.read(state + "/lock"), "a 2.9 or 3.4 macup writes only the pid")
    }

    func testWhoStartedTheRun() throws {
        func by(_ vars: [String: String]) throws -> String { try Env(["HOME": home].merging(vars) { $1 }).by }
        XCTAssertEqual(try by([:]), "terminal")
        XCTAssertEqual(try by(["MACUP_BY": "app"]), "app")
        XCTAssertEqual(try by(["MACUP_BY": "schedule"]), "schedule")
        XCTAssertEqual(try by(["MACUP_BY": "app,\"x"]), "terminal", "it goes into a CSV and JSON written by hand")
        XCTAssertEqual(try by(["XPC_SERVICE_NAME": Env.schedLabel]), "schedule", "macup's own weekly check, started by launchd")
    }

    func testTextKeepsItsLineBreaks() {
        XCTAssertEqual(JSON.text("rm: a: Operation not permitted\nrm: \"b\"\\c\t\u{1}"), #"rm: a: Operation not permitted\nrm: \"b\"\\c\t\u0001"#)
    }

    func testDetailIsTheFirstLinesTheCommandWrote() {
        let log = "$ rm -rf /x\nrm: /x/a: Operation not permitted\n\nrm: /x/b: Operation not permitted\nrm: /x/c: Operation not permitted\nrm: /x/d: Operation not permitted\n"
        XCTAssertEqual(Cleanup.detail(log), "rm: /x/a: Operation not permitted\nrm: /x/b: Operation not permitted\nrm: /x/c: Operation not permitted")
        XCTAssertEqual(Cleanup.reason(detail: "rm: /x/a: Operation not permitted"), .notAllowed)
        XCTAssertEqual(Cleanup.reason(detail: "mv: /x: Permission denied"), .notAllowed)
        XCTAssertEqual(Cleanup.reason(detail: "Error: docker daemon is not running"), .failed)
    }

    func testOutcomesSayMoreWithEvents() throws {
        let run = try makeRun(["clean", "--pick", "clean.logs:1"])
        run.outcomes = [Cleanup.ItemOutcome(key: "clean.logs:1", outcome: .failed, kb: 0, action: .delete, reason: .notAllowed, detail: "rm: a: Operation not permitted\nrm: b"),
                        Cleanup.ItemOutcome(key: "clean.orphan_data:2", outcome: .cleaned, kb: 512, action: .trash),
                        Cleanup.ItemOutcome(key: "clean.nope:3", outcome: .gone)]
        XCTAssertEqual(Cleanup.outcomesJSON(run),
                       #"[{"key":"clean.logs:1","result":"failed"},{"key":"clean.orphan_data:2","result":"cleaned"},{"key":"clean.nope:3","result":"gone"}]"#,
                       "plain --json stays as it is")
        let full = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(Cleanup.outcomesJSON(run, full: true).utf8)) as? [[String: Any]])
        XCTAssertEqual(full[0]["reason"] as? String, "not_allowed")
        XCTAssertEqual(full[0]["detail"] as? String, "rm: a: Operation not permitted\nrm: b")
        XCTAssertEqual(full[0]["kb"] as? Int, 0)
        XCTAssertEqual(full[1]["kb"] as? Int, 512)
        XCTAssertEqual(full[1]["action"] as? String, "trash")
        XCTAssertNil(full[1]["reason"])
        XCTAssertNil(full[1]["detail"])
        XCTAssertEqual(full[2]["result"] as? String, "gone")
        XCTAssertNil(full[2]["action"], "nothing has this key: nothing says what a clean would do")
    }

    func testHealthIsAnIdAPartAStateAndItsValues() throws {
        let uptime = try object(Health(id: "uptime", part: "mac", state: .warn, values: [("days", .int(16))]).json)
        XCTAssertEqual(uptime as NSDictionary, ["id": "uptime", "part": "mac", "state": "warn", "days": 16])
        let memory = try object(Health(id: "memory", part: "mac", state: .ok, values: [("free_pct", .number("48.5"))]).json)
        XCTAssertEqual(memory["free_pct"] as? Double, 48.5)
        XCTAssertNil(try object(Health(id: "memory", part: "mac", state: .ok, values: [("free_pct", .number(""))]).json)["free_pct"], "not measured: left out")
        XCTAssertNil(try object(Health(id: "battery", part: "mac", state: .ok, values: [("cycles", .number("12abc"))]).json)["cycles"])
        let crashes = try object(Health(id: "crashes", part: "mac", state: .ok, values: [("names", .names(["Zoom", "A \"b\""]))]).json)
        XCTAssertEqual(crashes["names"] as? [String], ["Zoom", "A \"b\""])
        let disk = try object(Health(id: "disk_health", part: "mac", state: .ok, values: [("smart", .text("Verified"))]).json)
        XCTAssertEqual(disk["smart"] as? String, "Verified")
    }

    func testUpdatesFromWhatTheToolsSay() throws {
        try FileManager.default.createDirectory(atPath: home + "/Applications/Xcode.app", withIntermediateDirectories: true)
        let run = try makeRun(["check"], vars: ["MACUP_APPS": home + "/Applications"])
        let xcode = try XCTUnwrap(Updates.appStoreUpdate(run, masLine: "497799835 Xcode (27.1 → 27.2)"))
        XCTAssertEqual([xcode.source, xcode.name, xcode.from, xcode.to, xcode.path], ["app_store", "Xcode", "27.1", "27.2", home + "/Applications/Xcode.app"])
        let named = try XCTUnwrap(Updates.appStoreUpdate(run, masLine: "1 Final Cut Pro (x) (10.8 → 11.0)"))
        XCTAssertEqual([named.name, named.from, named.to, named.path], ["Final Cut Pro (x)", "10.8", "11.0", ""], "no such app in the apps folders: no path")
        XCTAssertNil(Updates.appStoreUpdate(run, masLine: ""))

        let listed = """
            Software Update Tool

            Finding available software
            Software Update found the following new or updated software:
            * Label: macOS Tahoe 26.2-25C56
            \tTitle: macOS Tahoe 26.2, Version: 26.2, Size: 7123456KiB, Recommended: YES, Action: restart,
            * Label: Safari26.2-26.2
            \tTitle: Safari, Version: 26.2, Size: 123456KiB, Recommended: YES,
            """
        let found = Updates.macOSUpdates(listed, current: "26.1", utf8: true)
        XCTAssertEqual(found.map { [$0.source, $0.name, $0.from, $0.to, $0.path] },
                       [["macos", "macOS Tahoe 26.2", "26.1", "26.2", ""], ["macos", "Safari", "", "26.2", ""]])
        let json = try object(found[1].json)
        XCTAssertNil(json["from"], "no version known to compare with: left out")
        XCTAssertNil(json["path"])
    }

    func testAppStoreVersionFromApplesLookup() {
        XCTAssertEqual(Updates.lookupVersion(#"{"resultCount":1,"results":[{"bundleId":"net.whatsapp.WhatsApp","version":"26.44"}]}"#), "26.44")
        XCTAssertNil(Updates.lookupVersion(#"{"resultCount":0,"results":[]}"#), "Apple does not know the app")
        XCTAssertNil(Updates.lookupVersion("<html>"))
        XCTAssertTrue(Updates.isNewer("26.44", than: "26.40"))
        XCTAssertFalse(Updates.isNewer("26.40", than: "26.40"))
        XCTAssertFalse(Updates.isNewer("1.9", than: "1.10"))
    }

    func testAppStoreOfTheMacsRegion() {
        XCTAssertEqual(Updates.storeCountry("UA"), "ua")
        XCTAssertEqual(Updates.storeCountry("de"), "de")
        XCTAssertEqual(Updates.storeCountry(nil), "us", "region unknown")
        XCTAssertEqual(Updates.storeCountry(""), "us")
        XCTAssertEqual(Updates.storeCountry("001"), "us", "the world is no store")
        XCTAssertEqual(Updates.storeCountry("USA"), "us")
        XCTAssertEqual(Updates.lookupURL(bundleID: "com.example.known", country: "ua"),
                       "https://itunes.apple.com/lookup?bundleId=com.example.known&country=ua")
    }

    func testHistoryKeepsWhoRanItWhatWentToTheTrashAndTheReport() throws {
        let env = try Env(["HOME": home])
        try FileManager.default.createDirectory(atPath: (env.history as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try """
            2026-11-01 10:00,check,100,200,48,512,212,91,0,0,1
            2026-12-03 14:05,clean,300,400,,,,,0,2048,0,4096,app,/Users/me/Logs, with a comma/macup_2026-12-03_14-05-00.md

            """.write(toFile: env.history, atomically: true, encoding: .utf8)
        let context = OneOff.Context(try Arguments.parse(["history", "--json"]), env: env, translations: "{}")
        let runs = try XCTUnwrap(try object(History.json(context))["runs"] as? [[String: Any]])
        XCTAssertEqual(runs[0]["by"] as? String, "", "an older row")
        XCTAssertEqual(runs[0]["report"] as? String, "")
        XCTAssertTrue(runs[0]["trashed_kb"] is NSNull)
        XCTAssertEqual(runs[1]["trashed_kb"] as? Int, 4096)
        XCTAssertEqual(runs[1]["by"] as? String, "app")
        XCTAssertEqual(runs[1]["report"] as? String, "/Users/me/Logs, with a comma/macup_2026-12-03_14-05-00.md")
        XCTAssertEqual(runs[1]["warnings"] as? Int, 0)
    }

    func testHistoryJSONStaysJSONWhateverTheFileHolds() throws {
        let env = try Env(["HOME": home])
        try FileManager.default.createDirectory(atPath: (env.history as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try "2026-11-01 \"10\\00,che\"ck,nan,inf,-inf,1e999,,,0,0,1\n".write(toFile: env.history, atomically: true, encoding: .utf8)
        let context = OneOff.Context(try Arguments.parse(["history", "--json"]), env: env, translations: "{}")
        let runs = try XCTUnwrap(try object(History.json(context))["runs"] as? [[String: Any]])
        XCTAssertEqual(runs[0]["date"] as? String, "2026-11-01 \"10\\00")
        XCTAssertEqual(runs[0]["mode"] as? String, "che\"ck")
        for key in ["free_kb", "total_kb", "memory_free_pct", "swap_mb"] { XCTAssertTrue(runs[0][key] is NSNull, key) }
    }

    func testAReportsEntryStaysJSONWhateverItsName() throws {
        let entry = Reports.entryJSON(file: "/x/macup_a\"b\\c.md", mode: nil, kb: 4)
        let parsed = try object(entry)
        XCTAssertEqual(parsed["date"] as? String, Reports.date("/x/macup_a\"b\\c.md"))
        XCTAssertTrue(parsed["mode"] is NSNull)
    }

    func testARejectedCommandLineIsARefusedLineWithEvents() throws {
        let env = try Env(["HOME": home, "PATH": "/usr/bin:/bin", "MACUP_PATH": "keep"])
        for (failure, status) in [(Arguments.Failure.badLevel, Int32(2)), (.badLang, 2), (.unknownCommand("chek", lang: .en), 1)] {
            var fds: [Int32] = [0, 0]
            pipe(&fds)
            XCTAssertEqual(OneOff.rejected(failure, env: env, translations: "{}", events: true, fd: fds[1]), status)
            close(fds[1])
            let text = String(decoding: FileHandle(fileDescriptor: fds[0], closeOnDealloc: true).readDataToEndOfFile(), as: UTF8.self)
            XCTAssertEqual(text.filter { $0 == "\n" }.count, 1, text)
            let line = try object(text)
            XCTAssertEqual(line["event"] as? String, "refused")
            XCTAssertEqual(line["code"] as? String, "bad_argument")
            XCTAssertFalse((line["message"] as? String ?? "").isEmpty)
        }
    }

    func testAPartTheRunDoesNotHaveAddsNothingToTheResult() throws {
        let run = try makeRun(["check", "--json", "--events", "--only", "check.sizes"])
        run.parts = run.plannedParts()
        XCTAssertFalse(run.parts.contains("updates") || run.parts.contains("cleanup"), "\(run.parts)")
        Updates.run(run)
        XCTAssertTrue(run.updateSources.isEmpty, "sources are empty in a check without any updates: \(run.updateSources)")
        try FileManager.default.createDirectory(atPath: home + "/.Trash", withIntermediateDirectories: true)
        chmod(home + "/.Trash", 0)
        defer { chmod(home + "/.Trash", 0o755) }
        Checks.sizes(run)
        XCTAssertTrue(run.unseen.isEmpty, "no part done line would carry it: \(run.unseen)")
    }
}
