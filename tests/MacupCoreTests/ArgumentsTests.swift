@testable import MacupCore
@testable import macup
import XCTest

final class ArgumentsTests: XCTestCase {
    func env(_ extra: [String: String] = [:]) throws -> Env {
        var vars = ["HOME": NSTemporaryDirectory() + "macup-none-\(UUID().uuidString)", "PATH": "/usr/bin:/bin"]
        for (key, value) in extra { vars[key] = value }
        return try Env(vars)
    }

    func testParseMirrorsArgumentsSh() throws {
        var arguments = try Arguments.parse(["check", "--skip", "a", "--skip=b", "--only", "c", "--lang", "ua", "--no-color", "tasks"])
        XCTAssertEqual(arguments.command, .tasks)
        XCTAssertEqual(arguments.action, "check")
        XCTAssertTrue(arguments.dry)
        XCTAssertEqual(arguments.cliSkip, ",a,b")
        XCTAssertEqual(arguments.cliOnly, ",c")
        XCTAssertEqual(arguments.lang, .uk)
        XCTAssertTrue(arguments.noColor)

        arguments = try Arguments.parse(["schedule", "weekly", "lang", "--json", "reports", "clean", "help", "version"])
        XCTAssertEqual(arguments.command, .version, "the last command word wins")
        XCTAssertEqual(arguments.schedArg, "weekly")
        XCTAssertEqual(arguments.langArg, "", "lang takes no option as its word")
        XCTAssertEqual(arguments.repArg, "clean")
        XCTAssertTrue(arguments.json && arguments.quiet)

        arguments = try Arguments.parse(["--skip"])
        XCTAssertEqual(arguments.cliSkip, ",", "an option at the end takes an empty value")

        arguments = try Arguments.parse(["tasks", "--pick", "k1, k2"])
        XCTAssertEqual(arguments.pick, ",,k1,k2,")
        XCTAssertEqual(arguments.cliOnly, "clean.*")
        XCTAssertEqual(arguments.action, "clean")
        XCTAssertFalse(arguments.dry || arguments.doUpdate)

        XCTAssertThrowsError(try Arguments.parse(["--level", "huge", "help"]))
        XCTAssertThrowsError(try Arguments.parse(["--lang"]))
        XCTAssertThrowsError(try Arguments.parse(["help", "bogus"])) { XCTAssertEqual($0 as? Arguments.Failure, .unknownCommand("bogus", lang: nil)) }
        XCTAssertThrowsError(try Arguments.parse(["--lang", "uk", "bogus", "--lang", "ru"])) { XCTAssertEqual($0 as? Arguments.Failure, .unknownCommand("bogus", lang: .uk)) }
        XCTAssertEqual(try Arguments.parse(["--level=aggressive"]).level, 3)
        XCTAssertTrue(try Arguments.parse(["--deep"]).dry)
        XCTAssertFalse(try Arguments.parse(["update", "--deep"]).dry)
    }

    /// What each command line asks for: a one-off command, a run, or arguments.sh's rejection.
    func testCommandLines() throws {
        func asked(_ line: String) -> String {
            do {
                let arguments = try Arguments.parse(line.split(separator: " ").map(String.init))
                return arguments.command?.rawValue ?? (arguments.action ?? (arguments.deep ? "deep" : "menu"))
            } catch { return "rejected" }
        }
        XCTAssertEqual(asked("help --lang ru --no-color"), "help")
        XCTAssertEqual(asked("-v"), "version")
        XCTAssertEqual(asked("tasks --json"), "tasks")
        XCTAssertEqual(asked("check tasks"), "tasks", "a one-off command runs before the check")
        XCTAssertEqual(asked("self-update"), "self_update")
        XCTAssertEqual(asked("schedule weekly"), "schedule")
        for command in ["last", "history --json", "reports", "config", "lang uk", "uninstall --yes"] {
            XCTAssertEqual(asked(command), String(command.split(separator: " ")[0]))
        }
        XCTAssertEqual(asked(""), "menu", "the menu, or the help without a terminal")
        XCTAssertEqual(asked("all --only check.disk,update.brew,clean.derived_data --json"), "all")
        XCTAssertEqual(asked("--deep"), "deep")
        XCTAssertEqual(asked("clean --pick clean.derived_data:1"), "clean")
        XCTAssertEqual(asked("check --pick clean.derived_data:1"), "clean", "--pick cleans and checks nothing")
        for line in ["help bogus", "--lang xx help", "--level huge tasks", "bogus"] { XCTAssertEqual(asked(line), "rejected", line) }
        XCTAssertEqual(asked("check --only chek.disk"), "check", "an unknown id: the run says so")
    }

    /// `macup apps` only looks: whatever else is on the line, it never becomes an update, a cleanup or another command.
    func testAppsAlwaysWinsAndOnlyChecks() throws {
        for line in ["apps", "apps update", "update apps", "all apps", "apps clean --deep", "apps --pick clean.derived_data:1", "apps --only clean.trash",
                     "apps self-update", "uninstall apps --yes"] {
            let arguments = try Arguments.parse(line.split(separator: " ").map(String.init))
            XCTAssertTrue(arguments.apps && arguments.dry, line)
            XCTAssertNil(arguments.command, line)
            XCTAssertEqual(arguments.action, "check", line)
            XCTAssertEqual(arguments.cliOnly, "update.apps", line)
            XCTAssertEqual(arguments.pick, "", line)
            XCTAssertFalse(arguments.deep, line)
        }
        XCTAssertEqual(try Arguments.parse(["apps", "--help"]).command, .help)
        XCTAssertFalse(try Arguments.parse(["check"]).apps)
    }

    /// step_timeout_minutes with leading zeros is decimal: bash read 010 as octal 8 and gave up on 09 (intended difference).
    func testLeadingZerosAreDecimal() throws {
        let environment = try env()
        try FileManager.default.createDirectory(atPath: environment.confDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: environment.home) }
        for (text, seconds) in [("09", 540), ("010", 600), ("0008", 480), ("10", 600), ("0", 3600), ("x9", 3600)] {
            try "step_timeout_minutes = \(text)\n".write(toFile: environment.conf, atomically: true, encoding: .utf8)
            let settings = Settings(config: Config(env: environment), env: environment, cliSkip: "", cliOnly: "", cliEnable: "", cliLevel: nil)
            XCTAssertEqual(settings.stepSeconds, seconds, text)
        }
    }

    /// A limit too large to count in seconds is no limit: `* 60` trapped (exit 133 on every run), and `* 4` after a mas install.
    func testHugeStepLimitSaturates() throws {
        let environment = try env()
        try FileManager.default.createDirectory(atPath: environment.confDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: environment.home) }
        for (text, seconds, apps) in [("999999999999999999", Int.max, Int.max), ("99999999999999999", 5_999_999_999_999_999_940, Int.max),
                                      ("99999999999999999999", 3600, 14400), ("60", 3600, 14400)] {
            try "step_timeout_minutes = \(text)\n".write(toFile: environment.conf, atomically: true, encoding: .utf8)
            let settings = Settings(config: Config(env: environment), env: environment, cliSkip: "", cliOnly: "", cliEnable: "", cliLevel: nil)
            XCTAssertEqual(settings.stepSeconds, seconds, text)
            XCTAssertEqual(settings.stepSeconds.saturatingTimes(4), apps, text)
        }
        let shell = Shell(env: environment)
        XCTAssertEqual(shell.tl(Int.max, ["/bin/sh", "-c", "exit 3"]), 3, "the watchdog takes Int.max seconds")
        XCTAssertEqual(shell.timedCapture(Int.max, ["/bin/echo", "hi"]).data, Data("hi\n".utf8))
    }

    func testEnvironment() throws {
        XCTAssertThrowsError(try Env(["HOME": ""]))
        for root in ["/", "//", "/.", "/./", "/x/..", "/x/./../.."] { XCTAssertThrowsError(try Env(["HOME": root]), root) }
        for home in ["/h", "/../h", "/h/.", "/.h"] { XCTAssertNoThrow(try Env(["HOME": home]), home) }
        XCTAssertThrowsError(try Env(["HOME": "relative"]))
        var environment = try Env(["HOME": "/h", "PATH": "/usr/bin"])
        XCTAssertEqual(environment.path, "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/h/.local/bin:/h/.npm-global/bin:/h/.cargo/bin:/usr/bin:/bin:/usr/sbin:/sbin")
        XCTAssertEqual(environment.userPath, "/usr/bin")
        for given in [nil, "", ":", "/x::/y:"] as [String?] {
            let vars = ["HOME": "/h"].merging(given.map { ["PATH": $0] } ?? [:]) { $1 }
            let path = try Env(vars).path.split(separator: ":", omittingEmptySubsequences: false)
            XCTAssertFalse(path.contains(""), "an empty entry is the current folder: \(given ?? "unset")")
            XCTAssertTrue(["/usr/bin", "/bin", "/usr/sbin", "/sbin"].allSatisfy { path.contains(Substring($0)) }, given ?? "unset")
        }
        XCTAssertEqual(environment.conf, "/h/.config/macup/config")
        XCTAssertEqual(environment.lcCtype, "en_US.UTF-8")
        XCTAssertEqual(environment.apps, "/Applications:/h/Applications")
        XCTAssertEqual(environment.raw, "https://raw.githubusercontent.com/VitaliiDeveloper/macup")
        environment = try Env(["HOME": "/h", "PATH": "/x", "MACUP_PATH": "keep", "XDG_CONFIG_HOME": "/xdg", "LANG": "uk_UA.UTF-8", "MACUP_REPO": "me/fork",
                     "NO_COLOR": "", "MACUP_LANG": "", "TMPDIR": "/t/"])
        XCTAssertEqual(environment.path, "/x")
        XCTAssertEqual(environment.conf, "/xdg/macup/config")
        XCTAssertNil(environment.lcCtype)
        XCTAssertEqual(environment.repo, "me/fork")
        XCTAssertFalse(environment.noColor, "an empty NO_COLOR is no NO_COLOR")
        XCTAssertNil(environment.langHook)
        XCTAssertEqual(environment.tmpDir, "/t/")
    }

    /// The usage text of 2.9's help.sh; the fixtures mark bold with {B} and {N}.
    func testHelpIsUsage() {
        for lang in Lang.allCases {
            let usage = Checkout.fixture("ArgumentsTests-help-\(lang.rawValue).txt").replacingOccurrences(of: "{version}", with: Env.version)
            for colors in [Colors.off, Colors.on] {
                let expected = usage.replacingOccurrences(of: "{B}", with: colors.bold).replacingOccurrences(of: "{N}", with: colors.reset)
                XCTAssertEqual(Help.text(lang: lang, colors: colors, conf: "~/.config/macup/config"), expected, "help \(lang)")
            }
        }
    }

    /// 2.9 copies update themselves from the root macup, so it names this version (tools/release.sh checks it too).
    func testVersionIsRootMacup() {
        XCTAssertTrue(Checkout.read("macup").contains("\nMACUP_VERSION=\"\(Env.version)\"\n"))
    }

    /// The binary carries the translations; it carries no bash build.
    func testGeneratedSourcesAreCurrent() {
        XCTAssertEqual(Translations.json, Checkout.read("src/i18n/translations.json"), "run ./build.sh")
    }

    func testOfflineGuideRestoresMissingAndChangedFilesWithoutFollowingLinks() throws {
        let environment = try env()
        let manager = FileManager.default
        try manager.createDirectory(atPath: environment.home, withIntermediateDirectories: true)
        defer { try? manager.removeItem(atPath: environment.home) }
        let index = try Docs.localGuide(OfflineGuide.archive, env: environment)
        let directory = URL(fileURLWithPath: index).deletingLastPathComponent()
        let search = directory.appendingPathComponent("search.js")
        let original = try Data(contentsOf: search)
        try manager.removeItem(atPath: index)
        try Data("broken".utf8).write(to: search)
        XCTAssertEqual(try Docs.localGuide(OfflineGuide.archive, env: environment), index)
        XCTAssertTrue(try String(contentsOfFile: index, encoding: .utf8).contains("macup"))
        XCTAssertEqual(try Data(contentsOf: search), original)

        let outside = URL(fileURLWithPath: environment.home).appendingPathComponent("outside")
        try manager.createDirectory(at: outside, withIntermediateDirectories: false)
        let assets = directory.appendingPathComponent("assets")
        try manager.removeItem(at: assets)
        try manager.createSymbolicLink(at: assets, withDestinationURL: outside)
        XCTAssertThrowsError(try Docs.localGuide(OfflineGuide.archive, env: environment))
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: outside.path), [])
    }
}
