@testable import MacupCore
import XCTest

/// The updaters' parsing, with the answers 2.9's macup_helpers.py gave for the JSON and bash and sed for the rest.
final class UpdatesTests: XCTestCase {
    var home = ""

    override func setUpWithError() throws {
        home = (NSTemporaryDirectory() as NSString).resolvingSymlinksInPath + "/macup-updates-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: home + "/bin", withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: home) }

    func write(_ text: String, _ name: String) throws -> String {
        let path = "\(home)/\(name)"
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        return path
    }

    func testPluginsAsPythonReadsThem() throws {
        let cases = [
            (#"{"version":2,"plugins":{"zeta@m":[{"scope":"project","version":"1.0.0"},{"scope":"user","version":"1.2.0"}],"alpha@m":[{"gitCommitSha":"abcdef1234567"}],"Beta@m":{"version":"0.9"},"local@m":[{"scope":"local","version":"3"}]}}"#,
             "Beta@m 0.9\nalpha@m abcdef1\nzeta@m 1.2.0"),
            (#"{"b":{"version":2},"a":{"version":1.50},"c":{"version":true},"d":{"version":"","gitCommitSha":""},"e":[{"scope":null}]}"#, "a 1.5\nb 2\nc True\nd ?"),
            (#"{"plugins":{"a":{"version":"1"},"b":{"gitCommitSha":12345678},"c":{"version":"3"}}}"#, "a 1"),
            (#"{"plugins":{"é":{"version":"1"},"e\u0301":{"version":"2"},"z":{"version":"3"},"Z":{"version":"4"},"😀":{"version":"5"}}}"#, "Z 4\ne\u{301} 2\nz 3\n\u{E9} 1\n😀 5"),
            (#"{"plugins":{"dup":{"version":"1"},"other":{"version":"2"},"dup":{"version":"3"}}}"#, "dup 3\nother 2"),
            (#"{"plugins":[]}"#, ""), (#"[]"#, ""), (#"{"plugins":{"a":{"version":"1"}}"#, ""), ("not json", ""),
        ]
        for (json, expected) in cases {
            XCTAssertEqual(Updates.plugins(try write(json, "installed_plugins.json")), expected, json)
        }
    }

    func testSkillsAsPythonReadsThem() throws {
        let cases = [
            (#"{"version":3,"skills":{"web":{"skillFolderHash":"aaaaaaa111"},"Pdf":{"skillFolderHash":"bb"},"none":{}}}"#, "Pdf bb\nnone \nweb aaaaaaa"),
            (#"{"skills":{"a":{"skillFolderHash":"1234567890"},"b":{"skillFolderHash":null},"c":{"skillFolderHash":"x"}}}"#, "a 1234567"),
            (#"{"skills":{"a":{"skillFolderHash":"x"},"b":[]}}"#, "a x"), (#"{}"#, ""), (#"[]"#, ""), ("{", ""),
        ]
        for (json, expected) in cases {
            XCTAssertEqual(Updates.skillHashes(try write(json, ".skill-lock.json")), expected, json)
        }
    }

    func testNpmOutdatedAsPythonReadsIt() throws {
        let root = home + "/root"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: root + "/linked", withDestinationPath: home)
        let mixed = #"{"zlib":{"current":"1.0.0","latest":"1.1.0"},"aaa":{"current":"2.0.0","latest":"3.0.0-beta.1"},"linked":{"current":"1.0.0","latest":"2.0.0"},"git":{"current":"git","latest":"1.0.0"},"same":{"current":"1.0.0","latest":"1.0.0"},"num":{"current":1.5,"latest":"2.0.0"},"@scope/pkg":{"current":"10.20.30x","latest":"10.20.31"}}"#
        let cases: [(String, String?)] = [
            (mixed, "zlib 1.0.0 1.1.0\naaa 2.0.0 3.0.0-beta.1\n@scope/pkg 10.20.30x 10.20.31"),
            (#"{"a":{"current":"1.0.0","latest":"2.0.0"},"b":"oops","c":{"current":"1.0.0","latest":"2.0.0"}}"#, nil),
            (#"{"a":{"latest":"2.0.0"},"b":{"current":null,"latest":"2.0.0"}}"#, ""),
            (#"  {"a" : {"current" : "1.0.0" , "latest" : "1.0.1"} }  "#, "a 1.0.0 1.0.1"),
            ("{}", ""), ("[]", nil), ("", nil), ("npm ERR! offline", nil), (#"{"a":{"current":"1.0.0","latest":"2.0.0"}} trailing"#, nil),
        ]
        for (json, expected) in cases {
            XCTAssertEqual(Updates.npmOutdated(json, root: root), expected, json)
        }
        XCTAssertNil(Updates.npmOutdated("{}", root: root, status: 1))
        XCTAssertEqual(Updates.npmOutdated(mixed, root: ""), "zlib 1.0.0 1.1.0\naaa 2.0.0 3.0.0-beta.1\nlinked 1.0.0 2.0.0\n@scope/pkg 10.20.30x 10.20.31")
    }

    func makeRun(_ argv: [String] = ["check"]) throws -> Run {
        let env = try Env(["HOME": home, "PATH": "\(home)/bin:/usr/bin:/bin", "MACUP_PATH": "keep"])
        let arguments = try Arguments.parse(argv)
        let settings = Settings(config: Config(env: env), env: env, cliSkip: arguments.cliSkip, cliOnly: arguments.cliOnly, cliEnable: arguments.cliEnable, cliLevel: arguments.level)
        let out = makeTestOutput()
        out.json = true
        return Run(env: env, arguments: arguments, settings: settings, shell: Shell(env: env), out: out, report: Report(path: home + "/report.md", body: home + "/body"),
                   lock: RunLock(dir: home + "/lock", held: false), started: Date(), previous: "")
    }

    func testFailedUpdateChecksDoNotReportCurrent() throws {
        for tool in ["brew", "npm", "mas", "claude"] {
            let path = try write("#!/bin/bash\nexit 2\n", "bin/" + tool)
            chmod(path, 0o755)
        }
        let run = try makeRun()
        run.parts = ["updates"]
        Updates.brew(run)
        Updates.npm(run)
        Updates.appStore(run)
        Tools.mcp(run)
        XCTAssertFalse(run.out.items.contains { $0.kind == "ok" })
        XCTAssertEqual(run.out.warnings.count, 4)
        XCTAssertEqual(run.updateSources["app_store"], "unavailable")
        XCTAssertTrue(run.updateItems.isEmpty)
    }

    func testFailedRootLookupPreventsNpmInstall() throws {
        let path = try write("""
            #!/bin/sh
            case "$1" in
                root) echo /wrong; exit 1 ;;
                outdated) echo '{"package":{"current":"1.0.0","latest":"2.0.0"}}' ;;
                install) touch "$HOME/installed" ;;
            esac
            """, "bin/npm")
        chmod(path, 0o755)
        let run = try makeRun(["update"])
        Updates.npm(run)
        XCTAssertEqual(run.out.warnings.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home + "/installed"))
    }

    func testNpmOutdatedExitOneWithValidJSONMeansUpdatesAvailable() throws {
        let path = try write("""
            #!/bin/bash
            if [ "$1" = root ]; then echo "$HOME/root"; exit 0; fi
            printf '%s\\n' '{"package":{"current":"1.0.0","latest":"2.0.0"}}'
            exit 1
            """, "bin/npm")
        chmod(path, 0o755)
        let run = try makeRun()
        Updates.npm(run)
        XCTAssertEqual(run.out.warnings, ["npm globals: 1 outdated"])
    }

    func testNpmErrorJSONIsNotAListOfUpdates() throws {
        let path = try write("""
            #!/bin/bash
            printf '%s\\n' '{"error":{"code":"ENOTFOUND","summary":"offline"}}'
            exit 1
            """, "bin/npm")
        chmod(path, 0o755)
        let run = try makeRun()
        Updates.npm(run)
        XCTAssertEqual(run.out.warnings, ["npm globals: could not check for updates"])
    }

    func testQuietAppStoreUpdateNeverAsksForSudo() throws {
        let mas = try write("""
            #!/bin/bash
            if [ "$1" = outdated ]; then echo '1 Example (1.0 -> 2.0)'; else echo "$*" >>"$HOME/mas.log"; fi
            """, "bin/mas")
        let sudo = try write("""
            #!/bin/bash
            echo "$*" >>"$HOME/sudo.log"
            exit 1
            """, "bin/sudo")
        chmod(mas, 0o755)
        chmod(sudo, 0o755)
        let run = try makeRun(["update", "--quiet"])
        Updates.appStore(run)
        XCTAssertEqual(try String(contentsOfFile: home + "/sudo.log", encoding: .utf8), "-n true\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: home + "/mas.log"))
        XCTAssertEqual(run.out.errors, 1)
    }

    func testGrokFieldsAsSedReadsThem() throws {
        let keys = ["currentVersion", "latestVersion", "installer"]
        let cases = [
            (#"{"currentVersion":"1.0.70","latestVersion":"1.0.77","installer":"internal","error":null}"#, ["1.0.70", "1.0.77", "internal"]),
            (#"{"currentVersion": "1.0.70", "latestVersion":null}"#, ["", "", ""]),
            ("{\"latestVersion\":\"1\"}\n{\"latestVersion\":\"2\",\"x\":{\"latestVersion\":\"3\"}}\n{\"latestVersion\":\"4", ["", "1\n3", ""]),
            (#"{"latestVersion":"","installer":"brew"}"#, ["", "", "brew"]), ("", ["", "", ""]), ("plain text", ["", "", ""]),
        ]
        for (answer, expected) in cases {
            XCTAssertEqual(keys.map { Updates.jsonText(answer, $0) }, expected, answer)
        }
    }

    func testReadSplitsAsBashReadDoes() throws {
        let cases = [("a b c", "a|b c", "a|b|c"), ("  a   b  c d  ", "a|b  c d", "a|b|c d"), ("a", "a|", "a||"), ("", "|", "||"),
                     ("a\tb\t c ", "a|b\t c", "a|b|c"), ("pkg 1.0.0 2.0.0", "pkg|1.0.0 2.0.0", "pkg|1.0.0|2.0.0"), ("name ", "name|", "name||"),
                     ("Bar Baz Pro (2.10.3 → 3.0)", "Bar|Baz Pro (2.10.3 → 3.0)", "Bar|Baz|Pro (2.10.3 → 3.0)"), ("a\\b c", "a\\b|c", "a\\b|c|")]
        for (line, two, three) in cases {
            XCTAssertEqual(Updates.read(line, 2).joined(separator: "|"), two, line)
            XCTAssertEqual(Updates.read(line, 3).joined(separator: "|"), three, line)
        }
    }

    func testMasLinesAsSedCleansThem() throws {
        let cases = [("        1  Foo          (1.0    -> 1.1)", "1 Foo (1.0 → 1.1)"), ("123456789  Bar Baz Pro  (2.10.3 -> 3.0)", "123456789 Bar Baz Pro (2.10.3 → 3.0)"),
                     ("1 A -> B -> C", "1 A → B -> C"), ("\t2  tab", "\t2 tab"), ("   ", ""), ("x", "x")]
        for (line, expected) in cases { XCTAssertEqual(Updates.masLine(line), expected, line) }
    }

    func testSecondFieldAsAwkFindsIt() throws {
        let cases = [("007 old\n7 seven\nweb aaa", "7", "old\nseven"), ("1e1 ten\n10 other", "10", "ten\nother"), ("web aaa\npdf bbb\nweb ccc", "web", "aaa\nccc"),
                     ("a\\tb x", "a\\tb", ""), ("x 1", "y", ""), ("", "a", "")]
        for (text, name, expected) in cases { XCTAssertEqual(Updates.secondField(of: name, in: text), expected, "\(name) in \(text)") }
    }

    func testNewestVersionedFormulaAsSortFindsIt() throws {
        let cases = [(["node@9", "node@18", "node@24", "node@22"], "node@24"), (["python@3.9", "python@3.12", "python@3.10"], "python@3.12"),
                     (["node@20"], "node@20"), (["a@1.2.10", "a@1.2.9", "a@1.10"], "a@1.10")]
        for (list, expected) in cases { XCTAssertEqual(list.max(by: Updates.versionOrder), expected, "\(list)") }
    }

    func testMacOSTitlesAsAwkShortensThem() throws {
        let cases = [("Command Line Tools for Xcode, Version: 16.0, Size: 746159KiB, Recommended: YES, ", "Command Line Tools for Xcode 16.0"),
                     ("macOS Sequoia 15.1, Version: 15.1, Size: 1", "macOS Sequoia 15.1"), ("Safari, Version: 18.1", "Safari 18.1"), ("BridgeOS", "BridgeOS"),
                     ("Blank, Version: , Size: 1", "Blank"), ("", ""), (", Version: 2", " 2"), ("A, Version: 1, Version: 2", "A 1"), ("Café, Version: é", "Café"),
                     ("X, Version: 1.0,2", "X 1.0"), ("Tools 16.0.1, Version: 16.0", "Tools 16.0.1")]
        for (title, expected) in cases { XCTAssertEqual(Updates.title(title), expected, title) }
    }

    func testMacOSOfflineAsGrepFindsIt() throws {
        let offline = ["Software Update Tool: could not reach the server", "ERROR", "Not Connected", "No Internet connection", "OffLine", "terror", "Unable to"]
        let online = ["No new software available.", "no\ninternet", "unable  to", ""]
        for text in offline { XCTAssertTrue(Updates.saysOffline(text), text) }
        for text in online { XCTAssertFalse(Updates.saysOffline(text), text) }
    }

    func testTimedOutputWithErrorsKeepsWhatCameBeforeTheStop() throws {
        XCTAssertEqual(chmod(try write("#!/bin/sh\nexit 0\n", "bin/ps"), 0o755), 0)
        let listed = Updates.timedOutput(try makeRun(), 1, ["/bin/sh", "-c", "echo out; echo err >&2; exec sleep 30"], errors: true)
        XCTAssertEqual(listed.status, 124)
        XCTAssertEqual(listed.text, "out\nerr")
        XCTAssertEqual(Updates.timedOutput(try makeRun(), 5, ["/usr/bin/printf", "* Lab\\0el: X\\n\\n"]).text, "* Label: X")
    }

    func testJSONReaderRefusesWhatPythonRefuses() {
        let deep = String(repeating: "[", count: 5000) + String(repeating: "]", count: 5000)
        for bad in ["", "{", "[1,]", "{\"a\":1,}", "01", "1.", ".5", "\"tab\there\"", "{\"a\" 1}", "[1] [2]", "tru", "\"\\x\"", "\"\\u+abc\"", "\u{FEFF}{}", deep] {
            XCTAssertNil(JSONValue.parse(Data(bad.utf8)), bad)
        }
        for good in ["0", "-0.5e+3", "\"\\ud83d\\ude00\"", " [ ] ", "{\"a\":[1,{\"b\":null}]}", "NaN", "-Infinity", "\"\\u00e9\""] {
            XCTAssertNotNil(JSONValue.parse(Data(good.utf8)), good)
        }
        XCTAssertEqual(JSONValue.parse(Data("\"\\ud83d\\ude00\"".utf8))?.string, "😀")
    }
}
