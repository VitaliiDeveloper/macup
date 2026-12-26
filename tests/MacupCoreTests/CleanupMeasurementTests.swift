@testable import MacupCore
import XCTest

extension FailClosedTests {
    private func checkFailedPick(_ task: String, source: String, action: String) throws {
        let binary = Bundle(for: FailClosedTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("macup").path
        let key = Candidates.key(task: task, source: source)
        let shell = Shell(env: try Env(["HOME": home, "TMPDIR": home + "/tmp", "PATH": home + "/bin", "MACUP_PATH": "keep",
                                        "MACUP_APPS": home + "/Apps", "MACUP_SYSLIB": home + "/SysLib", "MACUP_BY": "app"]))
        tool("pgrep", "exit 1")
        tool("find", #"exec /usr/bin/find "$@""#)
        tool("rm", #"echo "rm: $2: Permission denied" >&2; exit 1"#)
        tool("du", #"""
        # Registration and the pre-clean measurement succeed. The next measurement fails.
        echo called >> "$TMPDIR/calls"
        [[ $(/usr/bin/wc -l < "$TMPDIR/calls") -le 2 ]] || exit 1
        exec /usr/bin/du "$@"
        """#)
        let response = shell.capture([binary, "clean", "--only", task, "--pick", key, "--json", "--events"])
        XCTAssertEqual(response.status, 3, response.output)
        func object(_ line: String) throws -> [String: Any] {
            try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        }
        let events = try Bash.lines(response.output).filter { !$0.isEmpty }.map(object)
        let result = try XCTUnwrap(events.last)
        XCTAssertEqual(result["event"] as? String, "result")
        XCTAssertEqual(result["failed_steps"] as? Int, 1)
        let done = try XCTUnwrap(events.first { $0["state"] as? String == "done" })
        let outcome = try XCTUnwrap((result["outcomes"] as? [[String: Any]])?.first)
        for item in [done, outcome] {
            XCTAssertEqual(item["key"] as? String, key)
            XCTAssertEqual(item["result"] as? String, "failed")
            XCTAssertEqual(item["reason"] as? String, "not_allowed")
            XCTAssertEqual(item["action"] as? String, action)
            XCTAssertEqual(item["kb"] as? Int, 0)
        }
        let history = shell.capture([binary, "history", "--json"])
        XCTAssertEqual(history.status, 0)
        let last = try XCTUnwrap((object(history.output)["runs"] as? [[String: Any]])?.last)
        XCTAssertEqual(last["by"] as? String, "app")
        for record in [result, last] {
            XCTAssertEqual(record["freed_kb"] as? Int, 0)
            XCTAssertEqual(record["trashed_kb"] as? Int, 0)
        }
    }

    func testDeniedWorkspaceMoveWithFailedDuInEventsAndHistory() throws {
        let workspace = home + "/Library/Application Support/Code/User/workspaceStorage/abc123"
        write(workspace + "/workspace.json", #"{"folder":"file://\#(home)/gone"}"#)
        write(workspace + "/state.vscdb", String(repeating: "x", count: 65536))
        folder("tmp")
        XCTAssertEqual(chmod(home, 0o555), 0)
        defer { chmod(home, 0o700) }
        try checkFailedPick("clean.editor_workspaces", source: Cleaners.itemsKey("ws|Code", workspace), action: "trash")
        XCTAssertTrue(exists(workspace + "/state.vscdb"))
        XCTAssertFalse(exists(home + "/.Trash"))
    }

    func testFailedEmptyWithFailedDuInEventsAndHistory() throws {
        write(".Trash/first", String(repeating: "x", count: 16384))
        write(".Trash/second")
        folder("tmp")
        try checkFailedPick("clean.trash", source: "empty|" + home + "/.Trash", action: "delete")
        XCTAssertTrue(exists(home + "/.Trash/first"))
        XCTAssertTrue(exists(home + "/.Trash/second"))
    }

    func testMixedTrashCountsOnlyConfirmedMovesEvenWhenDuPrintsPartialOutput() throws {
        let cache = home + "/Library/Caches"
        write(cache + "/locked/stays", String(repeating: "x", count: 16384))
        write(cache + "/moves", String(repeating: "x", count: 8192))
        XCTAssertEqual(chmod(cache + "/locked", 0o555), 0)
        defer { chmod(cache + "/locked", 0o755) }
        tool("du", #"""
        if [[ -e "$HOME/.Trash/moves" ]]; then printf '4\t%s\n' "$2"; exit 1; fi
        exec /usr/bin/du "$@"
        """#)
        let run = try makeRun(["clean"])
        run.register(task: "clean.test", level: 1, label: "Test", kb: 24, kind: .trash, paths: cache + "/moves\n" + cache + "/locked/stays")
        Cleanup.execute(run, 0)
        XCTAssertEqual(run.outcomes.first?.outcome, .failed)
        XCTAssertEqual(run.outcomes.first?.kb, 0)
        XCTAssertEqual(run.trashed, 8)
        XCTAssertEqual(run.freed, 0)
        XCTAssertTrue(run.didClean)
        XCTAssertTrue(exists(cache + "/locked/stays"))
        XCTAssertTrue(exists(home + "/.Trash/moves"))
        XCTAssertFalse(exists(cache + "/moves"))
    }

    func testSuccessfulMovesKeepOnlyCompleteMeasurements() throws {
        let cache = home + "/Library/Caches"
        write(cache + "/known", String(repeating: "x", count: 8192))
        write(cache + "/unknown", String(repeating: "x", count: 16384))
        tool("du", #"""
        if [[ "$2" == */unknown ]]; then printf '4\t%s\n' "$2"; exit 1; fi
        exec /usr/bin/du "$@"
        """#)
        let run = try makeRun(["clean"])
        run.register(task: "clean.test", level: 1, label: "Test", kb: 24, kind: .trash, paths: cache + "/known\n" + cache + "/unknown")
        Cleanup.execute(run, 0)
        XCTAssertEqual(run.outcomes.first?.outcome, .cleaned)
        XCTAssertEqual(run.outcomes.first?.kb, 8)
        XCTAssertEqual(run.trashed, 8)
        XCTAssertEqual(run.out.errors, 0)
        for name in ["known", "unknown"] {
            XCTAssertTrue(exists(home + "/.Trash/" + name))
            XCTAssertFalse(exists(cache + "/" + name))
        }
    }

    func testSuccessfulCommandCannotClaimAnUnmeasuredDecrease() throws {
        let cache = home + "/.npm"
        write(cache + "/keep", String(repeating: "x", count: 8192))
        tool("npm", #": > "$HOME/ran""#)
        tool("du", #"""
        if [[ -e "$HOME/ran" ]]; then printf '0\t'; exit 0; fi
        exec /usr/bin/du "$@"
        """#)
        let run = try makeRun(["clean"])
        run.register(task: "clean.npm", level: 1, label: "Test", kb: 8, kind: .cmd, paths: "npm", measureDir: cache)
        Cleanup.execute(run, 0)
        XCTAssertTrue(exists(home + "/ran"))
        XCTAssertTrue(exists(cache + "/keep"))
        XCTAssertEqual(run.outcomes.first?.outcome, .cleaned)
        XCTAssertEqual(run.freed, 0)
    }

    func testPartialEmptyWithUnmeasurableRemainderKeepsOnlyMeasuredSavings() throws {
        let cache = home + "/Library/Caches"
        write(cache + "/first/gone", String(repeating: "x", count: 8192))
        write(cache + "/second/gone")
        write(cache + "/second/keep", String(repeating: "x", count: 16384))
        tool("rm", #"[[ "$2" == */keep ]] && exit 1; exec /bin/rm "$@""#)
        tool("du", #"""
        if [[ "$2" == */second && ! -e "$2/gone" ]]; then printf '4\t%s\n' "$2"; exit 1; fi
        exec /usr/bin/du "$@"
        """#)
        let run = try makeRun(["clean"])
        run.register(task: "clean.test", level: 1, label: "Test", kb: 28, kind: .empty, paths: cache + "/first\n" + cache + "/second")
        Cleanup.execute(run, 0)
        XCTAssertEqual(run.outcomes.first?.outcome, .partial)
        XCTAssertEqual(run.outcomes.first?.kb, 8)
        XCTAssertEqual(run.freed, 8)
        XCTAssertEqual(run.out.errors, 0)
        XCTAssertFalse(exists(cache + "/first/gone"))
        XCTAssertFalse(exists(cache + "/second/gone"))
        XCTAssertTrue(exists(cache + "/second/keep"))
    }

    func testFailedLeftoverMoveCannotBecomePartialFromDuOutput() throws {
        let run = try makeRun(["clean"])
        let cache = home + "/Library/Caches/com.gone.app"
        write(cache + "/keep", String(repeating: "x", count: 16384))
        let state = Leftovers.state(run)
        state.data = [Leftovers.AppData(vendor: "com.gone", name: "Gone", paths: cache)]
        tool("du", #"""
        if [[ -e "$HOME/measured" ]]; then printf '4\t%s\n' "$2"; exit 1; fi
        : > "$HOME/measured"
        exec /usr/bin/du "$@"
        """#)
        run.register(task: "clean.orphan_data", level: 3, label: "Gone", kb: 16, kind: .cmd, paths: "odata:0", manual: true)
        Cleanup.execute(run, 0)
        XCTAssertEqual(run.outcomes.first?.outcome, .failed)
        XCTAssertEqual(run.trashed, 0)
        XCTAssertFalse(run.didClean)
        XCTAssertEqual(run.out.errors, 1)
        XCTAssertTrue(exists(cache + "/keep"))
    }
}
