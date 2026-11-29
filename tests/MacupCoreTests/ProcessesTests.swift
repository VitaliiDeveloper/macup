@testable import MacupCore
import XCTest

/// Programs left running (clean.stray_processes) and Claude Code sessions open in the Claude app (check.memory), judged
/// from a process table taken from a real Mac two days after a restart.
final class ProcessesTests: XCTestCase {
    static let me: uid_t = 501
    static let table = """
        1     0   0 19472 02-19:28:17 ??      /sbin/launchd
      820     1 501 32464 02-19:27:44 ??      /Applications/Translatium.app/Contents/MacOS/Translatium
     1679     1 501  3104 02-19:26:51 ??      /Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/XPCServices/com.apple.CoreSimulator.CoreSimulatorService.xpc/Contents/MacOS/com.apple.CoreSimulator.CoreSimulatorService
     9712     1 501 481104 02-19:00:18 ??     /Applications/Claude.app/Contents/MacOS/Claude
     9715     1 501  4672 02-19:00:18 ??      /Applications/Claude.app/Contents/Frameworks/Electron Framework.framework/Helpers/chrome_crashpad_handler --no-rate-limit
    20396  9712 501  1000 02-01:49:02 ??      /Applications/Claude.app/Contents/Helpers/disclaimer --pgroup -- /Users/me/Library/Application Support/Claude/claude-code/2.1.330/4262a1273231/claude.app/Contents/MacOS/claude --output-format stream-json --verbose
    20397 20396 501 100000 02-01:49:02 ??     /Users/me/Library/Application Support/Claude/claude-code/2.1.330/4262a1273231/claude.app/Contents/MacOS/claude --output-format stream-json --verbose --input-format stream-json
    20500 20397 501 50000 02-01:40:00 ??      node /Users/me/.npm/_npx/6583fba12287d067/node_modules/.bin/mcp-pdf-server --stdio
    23770  9712 501  1000    05:00:00 ??      /Applications/Claude.app/Contents/Helpers/disclaimer --pgroup -- /Users/me/Library/Application Support/Claude/claude-code/2.1.330/4262a1273231/claude.app/Contents/MacOS/claude --output-format stream-json
    23771 23770 501 150000    05:00:00 ??     /Users/me/Library/Application Support/Claude/claude-code/2.1.330/4262a1273231/claude.app/Contents/MacOS/claude --output-format stream-json --verbose
    26402     1 501 13216 01-18:38:05 ??      /Applications/Folder Preview.app/Contents/PlugIns/Folder Preview Extension.appex/Contents/MacOS/Folder Preview Extension
    27374     1 501   240 02-18:12:00 ??      /usr/bin/ssh-agent -l
    57046  9712 501   672 01-22:13:15 ??      /Applications/Claude.app/Contents/Helpers/disclaimer -- xcrun simctl spawn 11635C7D notifyutil -v -w com.apple.backboardd.orientation
    57050 57046 501   608 01-22:13:15 ??      /Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl spawn 11635C7D notifyutil -v
    68811     1 501 60496 01-23:13:43 ??      /Applications/Visual Studio Code.app/Contents/MacOS/Code
    93156     1 501  1000 01-18:19:09 ??      script -q /dev/null env HOME=/var/folders/xx/T/macup-diff.geitFK/home MACUP_LANG=en tests/macup_run tasks
    93160 93156 501   704 01-18:19:09 ttys002 /bin/bash /Users/me/macup/macup tasks
    72311 93160 501   336 01-18:08:48 ttys002 /bin/bash /Users/me/macup/macup tasks
    72313 72311 501   320 01-18:08:48 ttys002 /bin/bash /Users/me/macup/macup tasks
     5000     1 501  2000       20:00 ??      /usr/local/bin/node server.js
     5100     1 501  2000 03-00:00:00 ??      /opt/homebrew/bin/tmux new-session -d
     5200     1   0  2000 03-00:00:00 ??      /usr/local/bin/rootthing
     5300     1 501  9000 02-00:00:00 ttys009 /opt/homebrew/bin/python3 watcher.py
     5301   777 501  1000 02-00:00:00 ttys009 -zsh
     5400     1 501 40000 01-00:00:00 ??      /opt/homebrew/bin/node /Users/me/.npm/_npx/abc/node_modules/.bin/mcp-server-git --stdio
     5500     1 501  1000 03-00:00:00 ??      SCREEN -S work
     5501     1 501  1000 03-00:00:00 ??      ssh: /Users/me/.ssh/cm-git@github.com:22 [mux]
     5502     1 501 90000 03-00:00:00 ??      /Library/Java/JavaVirtualMachines/jdk-21.jdk/Contents/Home/bin/java -Xmx2g -cp gradle-daemon-main.jar org.gradle.launcher.daemon.bootstrap.GradleDaemon 8.10
     5503     1 501  1000 03-00:00:00 ??      adb -L tcp:5037 fork-server server --reply-fd 4
     5504     1 501  1000 03-00:00:00 ??      git fsmonitor--daemon run --detach --ipc-threads=8
     5505     1 501  1000 03-00:00:00 ??      /opt/homebrew/opt/postgresql@16/bin/postgres -D /opt/homebrew/var/postgresql@16
    """

    var table: [Processes.Process] { Processes.parse(Self.table) }

    func testParse() {
        XCTAssertEqual(table.count, 31)
        let session = table.first { $0.pid == 20397 }
        XCTAssertEqual(session?.parent, 20396)
        XCTAssertEqual(session?.kb, 100000)
        let seconds: Int64 = 2 * 86400 + 3600 + 49 * 60 + 2
        XCTAssertEqual(session?.seconds, seconds)
        XCTAssertEqual(session?.command, "/Users/me/Library/Application Support/Claude/claude-code/2.1.330/4262a1273231/claude.app/Contents/MacOS/claude --output-format stream-json --verbose --input-format stream-json",
                       "the command keeps its own spaces")
        XCTAssertEqual(Processes.elapsed("05"), 5)
        XCTAssertEqual(Processes.elapsed("20:00"), 1200)
        XCTAssertNil(Processes.elapsed("x:00"))
        XCTAssertTrue(Processes.parse("  12  1 501\n").isEmpty, "a line without all its fields is no process")
    }

    func testOnlyWhatNothingLooksAfterIsLeftRunning() {
        let found = Processes.strays(table, me: Self.me, ancestors: [], launchdJobs: [27374], minimum: 3600)
        XCTAssertEqual(found.map(\.root.pid), [93156, 5400],
                       "the test run and the MCP server; not apps, helpers, launchd jobs, macOS's own, tmux, screen, ssh, detached dev servers, another user's, a young one, one in an open terminal")
        XCTAssertEqual(found.first?.count, 4, "with what it started")
        let kb: Int64 = 1000 + 704 + 336 + 320
        XCTAssertEqual(found.first?.kb, kb)
        XCTAssertEqual(found.map { Processes.name($0.root.command) }, ["script", "mcp-server-git"])
    }

    func testAgeAndLaunchdAndMacupItself() {
        XCTAssertEqual(Processes.strays(table, me: Self.me, ancestors: [], launchdJobs: [], minimum: 3600).map(\.root.pid), [93156, 5400],
                       "ssh-agent is kept by name too")
        XCTAssertEqual(Processes.strays(table, me: Self.me, ancestors: [], launchdJobs: [], minimum: 60).map(\.root.pid), [93156, 5000, 5400], "the minimum age")
        let macup = Processes.ancestors(of: 72313, in: table)
        XCTAssertEqual(macup, [72313, 72311, 93160, 93156])
        XCTAssertEqual(Processes.strays(table, me: Self.me, ancestors: macup, launchdJobs: [], minimum: 3600).map(\.root.pid), [5400],
                       "the program macup runs inside is never offered")
    }

    /// macOS starts some of its own programs with a bare name (cloudphotod): their path says whose they are.
    func testABareNameIsJudgedByItsPath() {
        var daemon = Processes.parse("14012 1 501 2000 01:00:00 ?? cloudphotod")[0]
        XCTAssertEqual(Processes.strays([daemon], me: Self.me, ancestors: [], launchdJobs: [], minimum: 60).count, 1)
        daemon.executable = "/System/Library/PrivateFrameworks/CloudPhotoServices.framework/Versions/A/Support/cloudphotod"
        XCTAssertEqual(Processes.strays([daemon], me: Self.me, ancestors: [], launchdJobs: [], minimum: 60).count, 0)
        XCTAssertTrue(Processes.executable(getpid()).hasPrefix("/"), "proc_pidpath answers for this process")
    }

    func testClaudeSessionsOpenForADay() {
        let sessions = Processes.claudeSessions(table, me: Self.me, ancestors: Processes.ancestors(of: 20500, in: table))
        XCTAssertEqual(sessions.map(\.root.pid), [20397], "not the five-hour one, and not the disclaimer that starts it")
        XCTAssertEqual(sessions.first?.kb, 150000, "with the MCP server it started")
        XCTAssertEqual(sessions.first?.holdsMacup, true)
    }

    func testNames() {
        XCTAssertEqual(Processes.name("/bin/bash /tmp/x/stray-test.sh"), "stray-test.sh")
        XCTAssertEqual(Processes.name("python3 -u tools/serve.py --port 8"), "serve.py")
        XCTAssertEqual(Processes.name("/usr/bin/script -q /dev/null"), "script")
        XCTAssertTrue(Processes.isKept("ssh: /Users/me/.ssh/cm [mux]"))
        XCTAssertTrue(Processes.isKept("SCREEN -S work"))
        XCTAssertFalse(Processes.isKept("/opt/homebrew/bin/node server.js"))
        let i18n = I18n(lang: .en, translations: [:])
        XCTAssertEqual([59, 3600, 7200, 86400 * 3].map { Processes.age($0, i18n) }, ["0 min", "1 h", "2 h", "3 d"])
    }

    /// A range never takes a program left running: it may hold work. Its own number does.
    func testPickTakesItOnlyByItsOwnNumber() {
        let list = ["clean.a", "clean.stray_processes", "clean.b"].map {
            Candidate(task: $0, level: 3, auto: $0 != "clean.stray_processes", label: $0, kb: $0 == "clean.stray_processes" ? 0 : 2048, kind: .cmd,
                      paths: "", proc: "", measureDir: "", open: "", info: "", key: "")
        }
        let i18n = I18n(lang: .en, translations: [:])
        XCTAssertEqual(Pick.choose("1-3", list, i18n), [0, 2])
        XCTAssertEqual(Pick.choose("2", list, i18n), [1])
        XCTAssertEqual(Pick.choose("aggressive", list, i18n), [0, 2], "nor a level word")
    }
}
