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

    /// Stopping a tree stops every member, so a tree is listed only when every member could be listed on its own.
    func testATreeHoldingAKeptAnAppOrAnotherUsersMemberIsNeverListed() {
        let extra = ProcessTable.parse("""
            106000 1 501 1000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 /bin/sh /opt/homebrew/opt/mysql/bin/mysqld_safe --datadir=/opt/homebrew/var/mysql
            106001 106000 501 400000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 /opt/homebrew/opt/mysql/bin/mysqld --basedir=/opt/homebrew/opt/mysql
            106100 1 501 1000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 /bin/bash /Users/me/bin/start-db.sh
            106101 106100 501 400000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 /opt/homebrew/opt/postgresql@16/bin/postgres -D /opt/homebrew/var/postgresql@16
            106200 1 501 1000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 /bin/bash /Users/me/bin/open-app.sh
            106201 106200 501 1000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 /Applications/Foo.app/Contents/MacOS/Foo
            106300 1 501 1000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 /bin/bash /Users/me/bin/as-root.sh
            106301 106300 0 1000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 sudo /usr/local/bin/thing
            106400 1 501 1000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 /bin/bash /Users/me/bin/tunnel.sh
            106401 106400 501 1000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 ssh -N -L 5432:db:5432 host
            106500 1 501 1000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 /bin/bash /Users/me/bin/build.sh
            106501 106500 501 1000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 /usr/bin/make all
            106502 106501 501 1000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 cc -c main.c
            106503 106500 501 1000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 /usr/bin/make all
            """)
        let found = strays(rows: rows + extra)
        XCTAssertEqual(found.map(\.root.pid), [193156, 105400, 106500])
        XCTAssertEqual(found.last?.members.map(\.pid), [106500, 106501, 106502, 106503])
        XCTAssertTrue(ProcessTable.managed("/bin/sh /opt/homebrew/opt/mariadb/bin/mariadbd-safe --datadir=x"))
        XCTAssertEqual(found.last.map { Strays.names($0, I18n(lang: .en, translations: [:])) }, "make, cc")
    }

    /// The stop signals only this user's members still having the start time the table gave, each pinned to it.
    func testStopPinsEachMember() {
        let first = Shell.lstart(1_000_000).split(separator: "_").joined(separator: " "), second = Shell.lstart(9_000_000).split(separator: "_").joined(separator: " ")
        let listed = ProcessTable.parse("""
            106800 1 501 10 01:00:00 ?? \(first) /bin/bash run.sh
            106801 106800 501 10 01:00:00 ?? \(second) sleep 300
            106802 106800 0 10 01:00:00 ?? \(first) sudo thing
            106803 106800 501 10 01:00:00 ?? \(first) sleep 301
            """)
        let tree = ProcessTree(root: listed[0], members: listed, holdsMacup: false)
        let times: [pid_t: UInt64] = [106800: 1_000_000, 106801: 20_000_000, 106802: 1_000_000, 106803: 1_500_000]
        XCTAssertEqual(Strays.pinned(tree, me: 501, startTime: { times[$0] }), [106800: 1_000_000, 106803: 1_500_000],
                       "not the one whose pid went to a newer process, not root's")
    }

    func testNamesShowFiveAtMost() {
        let rows = ProcessTable.parse((0...7).map { "\(106600 + $0) \($0 == 0 ? 1 : 106600) 501 10 01:00:00 ?? Wed Nov 25 20:04:15 2026 /bin/tool\($0)" }.joined(separator: "\n"))
        let tree = ProcessTree(root: rows[0], members: rows, holdsMacup: false)
        XCTAssertEqual(Strays.names(tree, I18n(lang: .en, translations: [:])), "tool1, tool2, tool3, tool4, tool5 and 2 more")
    }

    /// `launchctl print gui/<uid>`: running services only, from the services block alone.
    func testLaunchdServices() {
        let printed = "gui/501 = {\n\ttype = User\n\tservices = {\n\t\t   72114      - \tapplication.com.apple.dt.Xcode.1\n\t\t       0      0 \tcom.apple.idle\n"
            + "\t\t   63066   (pe) \tcom.apple.syncdefaults\n\t}\n\tunmanaged processes = {\n\t\t   99      - \tnot.a.service\n\t}\n}\n"
        XCTAssertEqual(ProcessTable.services(printed), [72114, 63066])
        XCTAssertNil(ProcessTable.services("Could not find domain for login session\n"))
    }

    /// Fields and words go by bytes: a combining mark after a space does not glue two fields together.
    func testRowsSplitByBytes() {
        let row = ProcessTable.row("106700 1 501 100 01:00:00 ?? Wed Nov 25 20:04:15 2026 /bin/bash \u{301}run.sh --x")
        XCTAssertEqual(row?.command, "/bin/bash \u{301}run.sh --x")
        XCTAssertEqual(row.map { ProcessTable.name($0.command) }, "\u{301}run.sh")
        XCTAssertNil(ProcessTable.row("106701 1 501\u{301} 100 01:00:00 ?? Wed Nov 25 20:04:15 2026 x"), "not a number")
        XCTAssertTrue(ProcessTable.managed("/usr/sbin/\u{301}thing"))
    }

    /// A row ps prints that does not parse holds its tree; one without even a pid lists nothing at all.
    func testUnparsableRowsFailClosed() {
        let broken = "106950 1 501 1000 03-00:00:00 ?? Wed Nov 25 20:04:15 2026 /bin/bash /Users/me/bin/long.sh\n106951 106950 501 x 03-00:00:00 ?? broken"
        XCTAssertEqual(strays(rows: rows + ProcessTable.parse(broken)).map(\.root.pid), [193156, 105400], "its tree holds a row it cannot read")
        XCTAssertEqual(ProcessTable.parse(ProcessesTests.table + "\n?? broken"), [])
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
        for command in ["node server.js", "/bin/bash run.sh", "/usr/local/bin/sshd-like", "/Users/me/My Tools/run --port 6379"] { XCTAssertFalse(ProcessTable.managed(command), command) }
        for command in ["/Users/me/My Tools/redis-server --port 6379", "PM2 v5.4.2: God Daemon (/Users/me/.pm2)", "nginx: master process /opt/homebrew/opt/nginx/bin/nginx -g daemon off;",
                        "/opt/homebrew/bin/qemu-system-aarch64 -M virt", "/opt/homebrew/bin/gvproxy -listen", "/opt/homebrew/Cellar/erlang/27/lib/erlang/erts-15/bin/epmd -daemon"] {
            XCTAssertTrue(ProcessTable.managed(command), command)
        }
    }

    /// The start time macup checks before stopping reads as ps's lstart for the same process.
    func testStartTimeReadsAsPS() throws {
        let pid = getpid()
        let started = try XCTUnwrap(Shell.startTime(pid))
        let shell = Shell(env: try Env(["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "MACUP_PATH": "keep"]))
        let lstart = shell.capture(["env", "LC_ALL=C", "ps", "-o", "lstart=", "-p", String(pid)]).output
        XCTAssertEqual(Shell.lstart(started), lstart.split(whereSeparator: { $0 == " " || $0 == "\n" }).joined(separator: "_"))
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
        XCTAssertEqual(Pick.choose("2-2", list, i18n), [], "range-shaped, even of one")
        XCTAssertEqual(Pick.choose("aggressive", list, i18n), [], "a level takes only what a clean would")
    }
}
