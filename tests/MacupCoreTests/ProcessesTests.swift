import Darwin
@testable import MacupCore
import XCTest

/// Programs left running and Claude sessions, judged on a process table taken from a real Mac after two days: apps, their
/// helpers, launchd's jobs, Claude sessions, and one test run whose tool quit. Nothing here signals a process.
final class ProcessesTests: XCTestCase {
    static let me = 501
    static let table = """
        1 0 0 19472 02-19:28:17 ?? Wed Nov 25 20:04:15 2026 /sbin/launchd
        820 1 501 32464 02-19:27:44 ?? Wed Nov 25 20:04:15 2026 /Applications/Translatium.app/Contents/MacOS/Translatium
        1679 1 501 3104 02-19:26:51 ?? Wed Nov 25 20:04:15 2026 /Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/XPCServices/com.apple.CoreSimulator.CoreSimulatorService.xpc/Contents/MacOS/com.apple.CoreSimulator.CoreSimulatorService
        9712 1 501 481104 02-19:00:18 ?? Wed Nov 25 20:04:15 2026 /Applications/Claude.app/Contents/MacOS/Claude
        20396 9712 501 1000 02-01:49:02 ?? Wed Nov 25 20:04:15 2026 /Applications/Claude.app/Contents/Helpers/disclaimer --pgroup -- /Users/me/Library/Application Support/Claude/claude-code/2.1.330/4262a1273231/claude.app/Contents/MacOS/claude --output-format stream-json --verbose
        20397 20396 501 100000 02-01:49:02 ?? Wed Nov 25 20:04:15 2026 /Users/me/Library/Application Support/Claude/claude-code/2.1.330/4262a1273231/claude.app/Contents/MacOS/claude --output-format stream-json --verbose --input-format stream-json
        20500 20397 501 50000 02-01:40:00 ?? Wed Nov 25 20:04:15 2026 node /Users/me/.npm/_npx/6583fba12287d067/node_modules/.bin/mcp-pdf-server --stdio
        23770 9712 501 1000 05:00:00 ?? Wed Nov 25 20:04:15 2026 /Applications/Claude.app/Contents/Helpers/disclaimer --pgroup -- /Users/me/Library/Application Support/Claude/claude-code/2.1.330/4262a1273231/claude.app/Contents/MacOS/claude --output-format stream-json
        23771 23770 501 150000 05:00:00 ?? Wed Nov 25 20:04:15 2026 /Users/me/Library/Application Support/Claude/claude-code/2.1.330/4262a1273231/claude.app/Contents/MacOS/claude --output-format stream-json --verbose
        26402 1 501 13216 01-18:38:05 ?? Wed Nov 25 20:04:15 2026 /Applications/Folder Preview.app/Contents/PlugIns/Folder Preview Extension.appex/Contents/MacOS/Folder Preview Extension
        27374 1 501 240 02-18:12:00 ?? Wed Nov 25 20:04:15 2026 /usr/bin/ssh-agent -l
        68811 1 501 60496 01-23:13:43 ?? Wed Nov 25 20:04:15 2026 /Applications/Visual Studio Code.app/Contents/MacOS/Code
        193156 1 501 1000 01-18:19:09 ?? Wed Nov  4 09:01:02 2026 script -q /dev/null env HOME=/var/folders/xx/T/macup-diff.geitFK/home MACUP_LANG=en tests/macup_run tasks
        193160 193156 501 704 01-18:19:09 ttys002 Wed Nov 25 20:04:15 2026 /bin/bash /Users/me/macup/macup tasks
        172311 193160 501 336 01-18:08:48 ttys002 Wed Nov 25 20:04:15 2026 /bin/bash /Users/me/macup/macup tasks
        172313 172311 501 320 01-18:08:48 ttys002 Wed Nov 25 20:04:15 2026 /bin/bash /Users/me/macup/macup tasks
        5000 1 501 2000 20:00 ?? Wed Nov 25 20:04:15 2026 /usr/local/bin/node server.js
        5100 1 501 2000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 /opt/homebrew/bin/tmux new-session -d
        5200 1 0 2000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 /usr/local/bin/rootthing
        5300 1 501 9000 02-00:00:00 ttys009 Wed Nov 25 20:04:15 2026 /opt/homebrew/bin/python3 watcher.py
        5301 777 501 1000 02-00:00:00 ttys009 Wed Nov 25 20:04:15 2026 -zsh
        5500 1 501 1000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 SCREEN -S work
        5501 1 501 1000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 ssh: /Users/me/.ssh/cm-git@github.com:22 [mux]
        5502 1 501 90000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 /Library/Java/JavaVirtualMachines/jdk-21.jdk/Contents/Home/bin/java -Xmx2g -cp gradle-daemon-main.jar org.gradle.launcher.daemon.bootstrap.GradleDaemon 8.10
        5503 1 501 1000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 adb -L tcp:5037 fork-server server --reply-fd 4
        5504 1 501 1000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 git fsmonitor--daemon run --detach --ipc-threads=8
        5505 1 501 1000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 /opt/homebrew/opt/postgresql@16/bin/postgres -D /opt/homebrew/var/postgresql@16
        105400 1 501 40000 01-00:00:00 ?? Wed Nov 25 20:04:15 2026 /opt/homebrew/bin/node /Users/me/.npm/_npx/abc/node_modules/.bin/mcp-server-git --stdio
        """
    let rows = ProcessTable.parse(ProcessesTests.table)

    func strays(ancestors: Set<Int> = [], minimum: Int = 3600, rows given: [ProcessRow]? = nil) -> [ProcessTree] {
        ProcessTable.strays(given ?? rows, me: Self.me, ancestors: ancestors, minimum: minimum)
    }

    func testParse() {
        XCTAssertEqual(rows.count, 28)
        let script = rows.first { $0.pid == 193156 }
        XCTAssertEqual(script?.start, "Wed_Nov_4_09:01:02_2026")
        XCTAssertEqual(script?.tty, "??")
        XCTAssertEqual(script?.seconds, 86400 + 18 * 3600 + 19 * 60 + 9)
        XCTAssertEqual(rows.first { $0.pid == 26402 }?.command, "/Applications/Folder Preview.app/Contents/PlugIns/Folder Preview Extension.appex/Contents/MacOS/Folder Preview Extension")
        XCTAssertNil(ProcessTable.row("12 1 501 100 01:00 ?? Wed Nov 25 20:04:15 2026"), "no command")
        XCTAssertNil(ProcessTable.row("x 1 501 100 01:00 ?? Wed Nov 25 20:04:15 2026 cmd"))
        XCTAssertEqual(ProcessTable.seconds("05"), 5)
        XCTAssertEqual(ProcessTable.seconds("20:00"), 1200)
        XCTAssertEqual(ProcessTable.seconds("03-00:00:01"), 3 * 86400 + 1)
    }

    func testLeftRunningAreTheTestRunAndTheMCPServerOnly() {
        let found = strays()
        XCTAssertEqual(found.map(\.root.pid), [193156, 105400],
                       "not apps, their helpers, launchd's own, tmux, screen, an ssh master, detached dev servers, another user's, a young one, one in an open terminal")
        XCTAssertEqual(found.map(\.kb), [2360, 40000])
        XCTAssertEqual(found.map(\.count), [4, 1])
        XCTAssertEqual(found.map { ProcessTable.name($0.root.command) }, ["script", "mcp-server-git"])
    }

    func testYoungOneOnlyBelowTheMinimum() {
        XCTAssertTrue(strays(minimum: 0).contains { $0.root.pid == 5000 })
        XCTAssertFalse(strays(minimum: 1201).contains { $0.root.pid == 5000 })
    }

    func testTerminalStillOpenKeepsIt() {
        XCTAssertTrue(strays(rows: rows.filter { $0.pid != 5301 }).contains { $0.root.pid == 5300 }, "the terminal is closed")
    }

    func testMacupInsideIsNeverOffered() {
        let ancestors = ProcessTable.ancestors(of: 172313, rows)
        XCTAssertEqual(ancestors, [172313, 172311, 193160, 193156])
        XCTAssertEqual(strays(ancestors: ancestors).map(\.root.pid), [105400])
        XCTAssertEqual(ProcessTable.ancestors(of: 99_999_999, rows), [99_999_999], "macup's own pid, not in the table")
    }

    func testClaudeSessionsOpenForADay() {
        let sessions = ProcessTable.claudeSessions(rows, me: Self.me, ancestors: [])
        XCTAssertEqual(sessions.map(\.root.pid), [20397], "not the one open for five hours, not the disclaimer helper")
        XCTAssertEqual(sessions.first?.kb, 150_000, "with the MCP server it started")
        XCTAssertEqual(sessions.first?.holdsMacup, false)
        XCTAssertEqual(ProcessTable.claudeSessions(rows, me: Self.me, ancestors: [20500, 20397]).first?.holdsMacup, true)
        XCTAssertEqual(ProcessTable.claudeSessions(rows, me: 502, ancestors: []), [])
    }

    func testNames() {
        XCTAssertEqual(ProcessTable.name("/bin/bash /tmp/w/stray-test.sh"), "stray-test.sh")
        XCTAssertEqual(ProcessTable.name("python3.12 -u watcher.py --fast"), "watcher.py")
        XCTAssertEqual(ProcessTable.name("/usr/bin/node"), "node")
        XCTAssertEqual(ProcessTable.name("/opt/tool/run --x"), "run")
    }

    func testManaged() {
        for command in ["SCREEN -S w", "ssh: /x [mux]", "/opt/homebrew/bin/zellij --server /tmp/z", "/opt/homebrew/bin/redis-server *:6379", "/usr/sbin/cfprefsd", "java -jar kotlin-daemon --daemon",
                        "/Applications/A.app/Contents/MacOS/A"] {
            XCTAssertTrue(ProcessTable.managed(command), command)
        }
        for command in ["node server.js", "/bin/bash run.sh", "/usr/local/bin/sshd-like"] { XCTAssertFalse(ProcessTable.managed(command), command) }
    }

    /// The start time macup checks before stopping reads as ps's lstart for the same process.
    func testStartTimeReadsAsPS() throws {
        let pid = getpid()
        let started = try XCTUnwrap(Shell.startTime(pid))
        let shell = Shell(env: try Env(["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "MACUP_PATH": "keep"]))
        let lstart = shell.capture(["env", "LC_ALL=C", "ps", "-o", "lstart=", "-p", String(pid)]).output
        XCTAssertEqual(Strays.lstart(started), lstart.split(whereSeparator: { $0 == " " || $0 == "\n" }).joined(separator: "_"))
    }

    func testAges() {
        let i18n = I18n(lang: .en, translations: [:])
        XCTAssertEqual([59, 3599, 3600, 86399, 86400 * 3].map { Strays.age($0, i18n) }, ["0 min", "59 min", "1 h", "23 h", "3 d"])
    }

    func testRangesNeverTakeAProgramLeftRunning() {
        let list = ["clean.a", Strays.task, "clean.b"].map {
            Candidate(task: $0, level: 3, auto: false, label: $0, kb: $0 == Strays.task ? 0 : 2048, kind: .cmd, paths: "", proc: "", measureDir: "", open: "", info: "", key: "")
        }
        let i18n = I18n(lang: .en, translations: [:])
        XCTAssertTrue(list[1].visible)
        XCTAssertEqual(Pick.choose("1-3", list, i18n), [0, 2])
        XCTAssertEqual(Pick.choose("2", list, i18n), [1])
        XCTAssertEqual(Pick.choose("aggressive", list, i18n), [], "a level takes only what a clean would")
    }
}
