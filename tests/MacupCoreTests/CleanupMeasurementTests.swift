@testable import MacupCore
import XCTest

extension FailClosedTests {
    private func denyRemovalWithFailedDu() {
        tool("rm", #"echo "rm: $2: Permission denied" >&2; exit 1"#)
        tool("du", #"""
        # Registration and the pre-clean measurement succeed. The next measurement fails.
        echo called >> "$TMPDIR/calls"
        [[ $(/usr/bin/wc -l < "$TMPDIR/calls") -le 2 ]] || exit 1
        exec /usr/bin/du "$@"
        """#)
    }

    private func checkPick(_ task: String, source: String, action: String, expected: Cleanup.Outcome = .failed,
                           reason: Cleanup.Reason? = .notAllowed, freed: Int = 0, trashed: Int = 0) throws {
        let binary = Bundle(for: FailClosedTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("macup").path
        let key = Candidates.key(task: task, source: source)
        let shell = Shell(env: try Env(["HOME": home, "TMPDIR": home + "/tmp", "PATH": home + "/bin", "MACUP_PATH": "keep",
                                        "MACUP_APPS": home + "/Apps", "MACUP_SYSLIB": home + "/SysLib", "MACUP_BY": "app"]))
        tool("pgrep", "exit 1")
        if !exists(home + "/bin/find") { tool("find", #"exec /usr/bin/find "$@""#) }
        let response = shell.capture([binary, "clean", "--only", task, "--pick", key, "--json", "--events"])
        XCTAssertEqual(response.status, expected == .failed ? 3 : 0, response.output)
        func object(_ line: String) throws -> [String: Any] {
            try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        }
        let events = try Bash.lines(response.output).filter { !$0.isEmpty }.map(object)
        let result = try XCTUnwrap(events.last)
        XCTAssertEqual(result["event"] as? String, "result")
        XCTAssertEqual(result["failed_steps"] as? Int, expected == .failed ? 1 : 0)
        let done = try XCTUnwrap(events.first { $0["event"] as? String == "item" && $0["state"] as? String == "done" })
        let outcome = try XCTUnwrap((result["outcomes"] as? [[String: Any]])?.first)
        for item in [done, outcome] {
            XCTAssertEqual(item["key"] as? String, key)
            XCTAssertEqual(item["result"] as? String, expected.rawValue)
            XCTAssertEqual(item["reason"] as? String, reason?.rawValue)
            XCTAssertEqual(item["action"] as? String, action)
            XCTAssertEqual(item["kb"] as? Int, freed + trashed)
            XCTAssertEqual((item["detail"] as? String ?? "").isEmpty, reason == nil)
        }
        let history = shell.capture([binary, "history", "--json"])
        XCTAssertEqual(history.status, 0)
        let last = try XCTUnwrap((object(history.output)["runs"] as? [[String: Any]])?.last)
        XCTAssertEqual(last["by"] as? String, "app")
        for record in [result, last] {
            XCTAssertEqual(record["freed_kb"] as? Int, freed)
            XCTAssertEqual(record["trashed_kb"] as? Int, trashed)
        }
    }

    func testDeniedWorkspaceMoveWithFailedDuInEventsAndHistory() throws {
        let workspace = home + "/Library/Application Support/Code/User/workspaceStorage/abc123"
        write(workspace + "/workspace.json", #"{"folder":"file://\#(home)/gone"}"#)
        write(workspace + "/state.vscdb", String(repeating: "x", count: 65536))
        folder("tmp")
        XCTAssertEqual(chmod(home, 0o555), 0)
        defer { chmod(home, 0o700) }
        denyRemovalWithFailedDu()
        try checkPick("clean.editor_workspaces", source: Cleaners.itemsKey("ws|Code", workspace), action: "trash")
        XCTAssertTrue(exists(workspace + "/state.vscdb"))
        XCTAssertFalse(exists(home + "/.Trash"))
    }

    func testFailedEmptyWithFailedDuInEventsAndHistory() throws {
        write(".Trash/first", String(repeating: "x", count: 16384))
        write(".Trash/second")
        folder("tmp")
        denyRemovalWithFailedDu()
        try checkPick("clean.trash", source: "empty|" + home + "/.Trash", action: "delete")
        XCTAssertTrue(exists(home + "/.Trash/first"))
        XCTAssertTrue(exists(home + "/.Trash/second"))
    }

    func testRecursivePartialEmptyCountsOnlyVerifiedDecreaseInEventsAndHistory() throws {
        let nest = home + "/.Trash/nest"
        write(nest + "/free", String(repeating: "x", count: 8192))
        write(nest + "/locked/keep", String(repeating: "x", count: 16384))
        folder("tmp")
        XCTAssertEqual(chmod(nest + "/locked", 0o555), 0)
        defer { chmod(nest + "/locked", 0o755) }
        tool("du", #"exec /usr/bin/du "$@""#)
        tool("rm", #"[[ . -ef "$HOME/.Trash" && "$2" == ./nest ]] || exit 1; exec /bin/rm "$@""#)
        try checkPick("clean.trash", source: "empty|" + home + "/.Trash", action: "delete", expected: .partial, freed: 8)
        XCTAssertFalse(exists(nest + "/free"))
        XCTAssertTrue(exists(nest + "/locked/keep"))
    }

    func testPartialEmptyExcludesSiblingMovedBeforeListingInEventsAndHistory() throws {
        write(".Trash/sibling", String(repeating: "x", count: 16384))
        write(".Trash/nest/moved", String(repeating: "x", count: 8192))
        write(".Trash/nest/kept", String(repeating: "x", count: 4096))
        folder("tmp")
        tool("du", #"exec /usr/bin/du "$@""#)
        tool("find", #"""
        if [[ "$1" == "$HOME/.Trash" && "$2" == -mindepth ]]; then /bin/mv "$1/sibling" "$HOME/rescued"; fi
        exec /usr/bin/find "$@"
        """#)
        tool("rm", #"""
        [[ . -ef "$HOME/.Trash" && "$1" == -rv && "$2" == ./nest ]] || exit 1
        /bin/mv ./nest/moved "$HOME/removed" && echo ./nest/moved
        echo 'Permission denied' >&2
        exit 1
        """#)
        try checkPick("clean.trash", source: "empty|" + home + "/.Trash", action: "delete", expected: .partial, freed: 8)
        XCTAssertTrue(exists(home + "/rescued"))
        XCTAssertTrue(exists(home + "/removed"))
        XCTAssertTrue(exists(home + "/.Trash/nest/kept"))
    }

    func testEmptyDoesNotCreditAnAmbiguousDecreaseAfterListing() throws {
        write(".Trash/sibling", String(repeating: "x", count: 16384))
        write(".Trash/moved", String(repeating: "x", count: 8192))
        tool("du", #"""
        /usr/bin/du "$@" || exit 1
        if [[ "$2" == "$HOME/.Trash" && -e "$2/sibling" ]]; then /bin/mv "$2/sibling" "$HOME/rescued"; fi
        """#)
        tool("rm", #"[[ . -ef "$HOME/.Trash" && "$2" == ./moved ]] && /bin/mv ./moved "$HOME/removed""#)
        let run = try makeRun(["clean"])
        run.register(task: "clean.trash", level: 3, label: "Trash", kb: 24, kind: .empty, paths: home + "/.Trash")
        Cleanup.execute(run, 0)
        XCTAssertEqual(run.outcomes.first?.outcome, .partial)
        XCTAssertEqual(run.outcomes.first?.kb, 0)
        XCTAssertEqual(run.freed, 0)
        XCTAssertTrue(exists(home + "/rescued"))
        XCTAssertTrue(exists(home + "/removed"))
    }

    func testFailedRecursiveEmptyNeedsEvidenceAndCompleteMeasurements() throws {
        let cache = home + "/Library/Caches"
        write(cache + "/nest/free", String(repeating: "x", count: 8192))
        write(cache + "/nest/keep", String(repeating: "x", count: 16384))
        let run = try makeRun(["clean"])
        run.register(task: "clean.test", level: 1, label: "Test", kb: 24, kind: .empty, paths: cache)
        tool("rm", #": > "$HOME/attempted"; exit 1"#)
        tool("du", #"""
        if [[ -e "$HOME/attempted" ]]; then printf '16\t%s\n' "$2"; exit 0; fi
        exec /usr/bin/du "$@"
        """#)
        Cleanup.execute(run, 0)
        XCTAssertEqual(run.outcomes.last?.outcome, .failed)
        XCTAssertTrue(exists(cache + "/nest/free"))
        tool("rm", #"[[ "$2" == ./nest ]] && /bin/rm -v ./nest/free; exit 1"#)
        tool("du", #"""
        if [[ ! -e "$2/nest/free" ]]; then printf '4\t%s\n' "$2"; exit 1; fi
        exec /usr/bin/du "$@"
        """#)
        Cleanup.execute(run, 0)
        XCTAssertEqual(run.outcomes.last?.outcome, .failed)
        XCTAssertFalse(exists(cache + "/nest/free"))
        XCTAssertTrue(exists(cache + "/nest/keep"))
        XCTAssertFalse(run.didClean)
        XCTAssertEqual(run.freed, 0)
    }

    func testWorkspaceRenamedAfterMeasurementIsNotACleanup() throws {
        let workspace = home + "/Library/Application Support/Code/User/workspaceStorage/abc123"
        write(workspace + "/workspace.json", #"{"folder":"file://\#(home)/gone"}"#)
        write(workspace + "/state.vscdb", String(repeating: "x", count: 65536))
        folder("tmp")
        tool("du", #"""
        /usr/bin/du "$@" || exit 1
        if [[ -e "$TMPDIR/measured" && "$2" == "$HOME"/*/abc123 ]]; then /bin/mv "$2" "$HOME/rescued"; fi
        : > "$TMPDIR/measured"
        """#)
        try checkPick("clean.editor_workspaces", source: Cleaners.itemsKey("ws|Code", workspace), action: "trash", reason: .failed)
        XCTAssertTrue(exists(home + "/rescued/state.vscdb"))
        XCTAssertFalse(exists(home + "/.Trash"))
    }

    func testShrinkingWorkspaceCountsOnlyItsTrashDestinationInEventsAndHistory() throws {
        let workspace = home + "/Library/Application Support/Code/User/workspaceStorage/abc123"
        write(workspace + "/workspace.json", #"{"folder":"file://\#(home)/gone"}"#)
        write(workspace + "/state.vscdb", String(repeating: "x", count: 65536))
        write(".Trash/abc123/previous", String(repeating: "y", count: 16384))
        folder("tmp")
        tool("du", #"""
        /usr/bin/du "$@" || exit 1
        if [[ "$2" == "$HOME/Library/"*/abc123 ]]; then
            if [[ -e "$TMPDIR/measured" ]]; then /bin/mv "$2/state.vscdb" "$HOME/rescued"; fi
            : > "$TMPDIR/measured"
        fi
        """#)
        try checkPick("clean.editor_workspaces", source: Cleaners.itemsKey("ws|Code", workspace), action: "trash",
                      expected: .cleaned, reason: nil, trashed: 4)
        XCTAssertTrue(exists(home + "/rescued"))
        XCTAssertTrue(exists(home + "/.Trash/abc123/previous"))
        XCTAssertTrue(exists(home + "/.Trash/abc123 2/workspace.json"))
        XCTAssertFalse(exists(workspace))
    }

    func testTrashContentsGoneAfterRegistrationAreNotACleanup() throws {
        write(".Trash/file", String(repeating: "x", count: 16384))
        folder("tmp")
        tool("du", #"""
        /usr/bin/du "$@" || exit 1
        if [[ "$2" == "$HOME/.Trash" && -e "$2/file" ]]; then /bin/mv "$2/file" "$HOME/rescued"; fi
        """#)
        tool("rm", #": > "$HOME/attempted"; exit 1"#)
        try checkPick("clean.trash", source: "empty|" + home + "/.Trash", action: "delete", reason: .failed)
        XCTAssertTrue(exists(home + "/rescued"))
        XCTAssertTrue(Leftovers.isEmptyFolder(home + "/.Trash"))
        XCTAssertFalse(exists(home + "/attempted"))
    }

    func testTrashFileGoneWhenRemovalStartsEarnsNoCredit() throws {
        write(".Trash/single", String(repeating: "x", count: 16384))
        folder("tmp")
        tool("du", #"exec /usr/bin/du "$@""#)
        tool("rm", #"""
        [[ . -ef "$HOME/.Trash" && "$2" == ./single ]] || exit 1
        /bin/mv ./single "$HOME/rescued" || exit 1
        exec /bin/rm "$@"
        """#)
        try checkPick("clean.trash", source: "empty|" + home + "/.Trash", action: "delete", reason: .failed)
        XCTAssertTrue(exists(home + "/rescued"))
    }

    func testTrashEmptiedByAnotherProcessBeforeListingIsNotACleanup() throws {
        write(".Trash/file", String(repeating: "x", count: 16384))
        folder("tmp")
        tool("du", #"exec /usr/bin/du "$@""#)
        tool("find", #"""
        if [[ "$1" == "$HOME/.Trash" && "$2" == -mindepth ]]; then /bin/mv "$1/file" "$HOME/rescued"; fi
        exec /usr/bin/find "$@"
        """#)
        tool("rm", #": > "$HOME/attempted"; exit 1"#)
        try checkPick("clean.trash", source: "empty|" + home + "/.Trash", action: "delete", reason: .failed)
        XCTAssertTrue(exists(home + "/rescued"))
        XCTAssertTrue(Leftovers.isEmptyFolder(home + "/.Trash"))
        XCTAssertFalse(exists(home + "/attempted"))
    }

    func testEmptyListingDistinguishesAZeroByteFileFromAnEmptyRoot() throws {
        let cache = home + "/Library/Caches"
        write(cache + "/file", "")
        tool("find", #"""
        if [[ "$1" == "$HOME/Library/Caches" && -e "$1/file" ]]; then /bin/mv "$1/file" "$HOME/rescued"; fi
        exec /usr/bin/find "$@"
        """#)
        tool("rm", #": > "$HOME/attempted"; exit 1"#)
        let run = try makeRun(["clean"])
        run.register(task: "clean.test", level: 1, label: "Test", kb: 0, kind: .empty, paths: cache + "\n" + cache + "/missing")
        Cleanup.execute(run, 0)
        XCTAssertFalse(run.didClean)
        XCTAssertTrue(exists(home + "/rescued"))
        Cleanup.execute(run, 0)
        XCTAssertEqual(run.outcomes.map(\.outcome), [.failed, .cleaned])
        XCTAssertEqual(run.freed, 0)
        XCTAssertFalse(exists(home + "/attempted"))
    }

    func testTrashRootRenamedAfterMeasurementIsNotACleanup() throws {
        write(".Trash/file", String(repeating: "x", count: 8192))
        folder("tmp")
        tool("du", #"""
        /usr/bin/du "$@" || exit 1
        echo called >> "$TMPDIR/calls"
        if [[ $(/usr/bin/wc -l < "$TMPDIR/calls") -eq 2 && "$2" == "$HOME/.Trash" ]]; then /bin/mv "$2" "$HOME/rescued"; fi
        """#)
        tool("rm", "exit 1")
        try checkPick("clean.trash", source: "empty|" + home + "/.Trash", action: "delete", reason: .failed)
        XCTAssertTrue(exists(home + "/rescued/file"))
        XCTAssertFalse(exists(home + "/.Trash"))
    }

    func testTrashRootGoneBeforeMeasurementIsNotACleanup() throws {
        write(".Trash/file", String(repeating: "x", count: 8192))
        folder("tmp")
        tool("du", #"""
        /usr/bin/du "$@" || exit 1
        if [[ "$2" == "$HOME/.Trash" ]]; then /bin/mv "$2" "$HOME/rescued"; fi
        """#)
        tool("rm", #": > "$HOME/unexpected"; exit 1"#)
        try checkPick("clean.trash", source: "empty|" + home + "/.Trash", action: "delete", reason: .failed)
        XCTAssertTrue(exists(home + "/rescued/file"))
        XCTAssertFalse(exists(home + "/unexpected"))
    }

    func testMissingOptionalPathsAndMeasuredZeroByteRemoval() throws {
        let cache = home + "/Library/Caches"
        folder("Library/Caches/empty")
        write(cache + "/known", String(repeating: "x", count: 8192))
        write(cache + "/file", "")
        tool("rm", #"[[ . -ef "$HOME/Library/Caches" && "$2" == ./known ]] || exit 1; exec /bin/rm "$@""#)
        tool("du", #"""
        /usr/bin/du "$@" || exit 1
        if [[ "$2" == "$HOME/Library/Caches/file" ]]; then /bin/mv "$2" "$HOME/rescued"; fi
        """#)
        let run = try makeRun(["clean"])
        run.register(task: "clean.test", level: 1, label: "Empty", kb: 0, kind: .empty, paths: cache + "/missing\n" + cache + "/empty")
        run.register(task: "clean.test", level: 1, label: "Group", kb: 8, kind: .rm, paths: cache + "/known\n" + cache + "/missing")
        run.register(task: "clean.test", level: 1, label: "Remove", kb: 0, kind: .rm, paths: cache + "/file")
        run.register(task: "clean.test", level: 1, label: "Absent", kb: 0, kind: .rm, paths: cache + "/missing\n" + cache + "/absent")
        for index in run.candidates.list.indices { Cleanup.execute(run, index) }
        XCTAssertEqual(run.outcomes.map(\.outcome), [.cleaned, .cleaned, .failed, .failed])
        XCTAssertEqual(run.freed, 8)
        XCTAssertFalse(exists(cache + "/known"))
        XCTAssertTrue(exists(cache + "/empty"))
        XCTAssertTrue(exists(home + "/rescued"))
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

    func testTrashNeedsCompleteDestinationMeasurementsAndCannotExceedTheSource() throws {
        let cache = home + "/Library/Caches"
        let paths = ["failed", "truncated", "grew"].map { cache + "/" + $0 }
        for path in paths { write(path + "/file", String(repeating: "x", count: 8192)) }
        tool("du", #"""
        case "$2" in
            "$HOME/.Trash/failed") printf '4\t%s\n' "$2"; exit 1 ;;
            "$HOME/.Trash/truncated") printf '4\t'; exit 0 ;;
            "$HOME/.Trash/grew") printf '16\t%s\n' "$2"; exit 0 ;;
        esac
        exec /usr/bin/du "$@"
        """#)
        let run = try makeRun(["clean"])
        for path in paths { run.register(task: "clean.test", level: 1, label: "Test", kb: 8, kind: .trash, paths: path) }
        for index in run.candidates.list.indices { Cleanup.execute(run, index) }
        XCTAssertEqual(run.outcomes.map(\.outcome), [.cleaned, .cleaned, .cleaned])
        XCTAssertEqual(run.outcomes.map(\.kb), [0, 0, 8])
        XCTAssertEqual(run.trashed, 8)
        XCTAssertEqual(run.freed, 0)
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

    private func orphanCache() throws -> String {
        let cache = home + "/Library/Caches/com.example.gone"
        let agent = ["Label": "com.example.gone", "Program": home + "/Apps/Gone.app/Contents/MacOS/Gone"]
        folder("Library/LaunchAgents")
        try PropertyListEncoder().encode(agent).write(to: URL(fileURLWithPath: home + "/Library/LaunchAgents/com.example.gone.plist"))
        write(cache + "/file", String(repeating: "x", count: 8192))
        folder("tmp")
        tool("lsof", #"printf 'p1\ncSomeApp\nn/\n'"#)
        tool("mkdir", #"[[ "$2" == "$HOME/.Trash" ]] || exit 1; exec /bin/mkdir "$@""#)
        return cache
    }

    func testOrphanRenamedAfterMeasurementIsNotATrashMove() throws {
        let cache = try orphanCache()
        tool("du", #"""
        /usr/bin/du "$@" || exit 1
        echo called >> "$TMPDIR/calls"
        if [[ $(/usr/bin/wc -l < "$TMPDIR/calls") -eq 3 && "$2" == "$HOME/Library/Caches/com.example.gone" ]]; then
            /bin/mv "$2" "$HOME/rescued"
        fi
        """#)
        try checkPick("clean.orphan_data", source: "odata|" + cache, action: "trash", reason: .failed)
        XCTAssertTrue(exists(home + "/rescued/file"))
        XCTAssertFalse(exists(home + "/.Trash"))
    }

    func testShrinkingOrphanCountsOnlyMovedDataInEventsAndHistory() throws {
        let cache = try orphanCache()
        write(cache + "/extra", String(repeating: "y", count: 65536))
        tool("du", #"exec /usr/bin/du "$@""#)
        tool("mkdir", #"""
        [[ "$2" == "$HOME/.Trash" ]] || exit 1
        /bin/mv "$HOME/Library/Caches/com.example.gone/extra" "$HOME/rescued" || exit 1
        exec /bin/mkdir "$@"
        """#)
        try checkPick("clean.orphan_data", source: "odata|" + cache, action: "trash", expected: .cleaned, reason: nil, trashed: 8)
        XCTAssertTrue(exists(home + "/rescued"))
        XCTAssertTrue(exists(home + "/.Trash/com.example.gone/file"))
        XCTAssertFalse(exists(cache))
    }

    func testDeniedOrphanTrashCreationIncludesPermissionError() throws {
        let cache = try orphanCache()
        tool("du", #"exec /usr/bin/du "$@""#)
        XCTAssertEqual(chmod(home, 0o555), 0)
        defer { chmod(home, 0o700) }
        try checkPick("clean.orphan_data", source: "odata|" + cache, action: "trash")
        XCTAssertTrue(exists(cache + "/file"))
        XCTAssertFalse(exists(home + "/.Trash"))
    }

    func testPartialOrphanMoveWithZeroOrUnknownSize() throws {
        let stays = home + "/Library/Logs/com.gone.stays"
        write(stays + "/keep")
        tool("du", #"[[ "$2" == */unknown ]] && exit 1; exec /usr/bin/du "$@""#)
        for name in ["empty", "unknown"] {
            let run = try makeRun(["clean"])
            let path = home + "/Library/Caches/" + name
            write(path, name == "empty" ? "" : "data")
            let state = Leftovers.state(run)
            state.allow = path
            state.data = [Leftovers.AppData(vendor: "com.gone", name: "Gone", paths: path + "\n" + stays)]
            run.register(task: "clean.orphan_data", level: 3, label: "Gone", kb: 8, kind: .cmd, paths: "odata:0", manual: true)
            Cleanup.execute(run, 0)
            XCTAssertEqual(run.outcomes.first?.outcome, .partial, name)
            XCTAssertEqual(run.outcomes.first?.kb, 0)
            XCTAssertEqual(run.trashed, 0)
            XCTAssertTrue(run.didClean)
            XCTAssertEqual(run.out.errors, 0)
            XCTAssertTrue(exists(home + "/.Trash/" + name))
            XCTAssertTrue(exists(stays + "/keep"))
        }
    }

    func testOverlappingOrphansOnlySkipConfirmedMoves() throws {
        let cache = home + "/Library/Caches/com.gone"
        let child = cache + "/child"
        for allowed in [cache + "\n" + child, child] {
            let run = try makeRun(["clean"])
            write(child, String(repeating: "x", count: 8192))
            let state = Leftovers.state(run)
            state.allow = allowed
            state.data = [Leftovers.AppData(vendor: "com.gone", name: "Gone", paths: cache + "\n" + child)]
            let result = Leftovers.removeData(run, 0)
            XCTAssertEqual(result.status, allowed == child ? Cleanup.partly : 0)
            XCTAssertEqual(result.freed, 8)
            XCTAssertFalse(exists(child))
        }
    }

    func testAgentAndDataPicksCountTheUpdaterAndEmptyParentOnce() throws {
        let parent = home + "/Library/Application Support/Example"
        let program = parent + "/Updater/tool"
        let agent = ["Label": "com.example.updater", "Program": program]
        write(program, String(repeating: "x", count: 8192))
        folder("Library/LaunchAgents")
        try PropertyListEncoder().encode(agent).write(to: URL(fileURLWithPath: home + "/Library/LaunchAgents/com.example.updater.plist"))
        for name in ["codesign", "launchctl", "pgrep"] { tool(name, "exit 1") }
        tool("mkdir", #"[[ "$2" == "$HOME/.Trash" ]] || exit 1; exec /bin/mkdir "$@""#)
        let run = try makeRun(["clean", "--only", "clean.orphan_agents,clean.orphan_data"])
        Leftovers.registerCandidates(run)
        XCTAssertEqual(run.candidates.list.map(\.task), ["clean.orphan_agents", "clean.orphan_data"])
        for index in run.candidates.list.indices { Cleanup.execute(run, index) }
        XCTAssertEqual(run.outcomes.map(\.outcome), [.cleaned, .cleaned])
        XCTAssertEqual(run.outcomes.map(\.kb), [8, 0])
        XCTAssertEqual(run.trashed, 8)
        XCTAssertTrue(exists(home + "/.Trash/Updater/tool"))
        XCTAssertTrue(Leftovers.isEmptyFolder(home + "/.Trash/Example"))

        let otherRun = try makeRun(["clean"])
        Leftovers.state(otherRun).data = Leftovers.state(run).data
        Leftovers.state(otherRun).allow = parent
        XCTAssertEqual(Leftovers.removeData(otherRun, 0).status, 1)

        let state = Leftovers.state(run)
        state.data = [Leftovers.AppData(vendor: "com.example", name: "Example", paths: parent + "/missing")]
        state.allow += parent + "/missing\n"
        XCTAssertEqual(Leftovers.removeData(run, 0).status, 1)
    }

    func testDirectTrashCountsAParentAndItsChildOnce() throws {
        let run = try makeRun(["clean"])
        let cache = home + "/Library/Caches/parent"
        write(cache + "/child", String(repeating: "x", count: 8192))
        run.register(task: "clean.test", level: 1, label: "Test", kb: 8, kind: .trash, paths: cache + "\n" + cache + "/child")
        Cleanup.execute(run, 0)
        XCTAssertEqual(run.outcomes.first?.outcome, .cleaned)
        XCTAssertEqual(run.outcomes.first?.kb, 8)
        XCTAssertEqual(run.trashed, 8)
        XCTAssertTrue(exists(home + "/.Trash/parent/child"))
    }

    func testContainerEmptiedByAnotherProcessDoesNotCountAsMoved() throws {
        let run = try makeRun(["clean"], config: "dev_container_prefixes = dev.example\n")
        let container = home + "/Library/Containers/dev.example.test"
        write(container + "/Data/file", String(repeating: "x", count: 8192))
        write(container + "/" + Leftovers.containerMarker)
        tool("mdfind", "exit 0")
        tool("du", #"""
        /usr/bin/du "$@" || exit 1
        if [[ "$2" == "$HOME/Library/Containers/dev.example.test" && -d "$2/Data" ]]; then /bin/mv "$2/Data" "$HOME/rescued"; fi
        """#)
        run.register(task: "clean.dev_containers", level: 3, label: "Test", kb: 8, kind: .cmd, paths: "devc:" + container, manual: true)
        Cleanup.execute(run, 0)
        XCTAssertTrue(exists(home + "/rescued/file"))
        XCTAssertTrue(exists(container + "/" + Leftovers.containerMarker))
        XCTAssertEqual(run.outcomes.first?.outcome, .failed)
        XCTAssertEqual(run.trashed, 0)
        XCTAssertFalse(run.didClean)

        try FileManager.default.moveItem(atPath: home + "/rescued", toPath: container + "/Data")
        write(container + "/extra", String(repeating: "y", count: 4096))
        Cleanup.execute(run, 0)
        XCTAssertEqual(run.outcomes.last?.outcome, .partial)
        XCTAssertEqual(run.trashed, 4)
        XCTAssertTrue(exists(home + "/rescued/file"))
        XCTAssertFalse(exists(container + "/extra"))
    }

    func testContainerWithShrinkingChildCountsOnlyWhatReachedTrash() throws {
        let container = home + "/Library/Containers/dev.example.test"
        write(container + "/Data/file", String(repeating: "x", count: 8192))
        write(container + "/Data/extra", String(repeating: "y", count: 16384))
        write(container + "/" + Leftovers.containerMarker)
        tool("mdfind", "exit 0")
        tool("du", #"""
        /usr/bin/du "$@" || exit 1
        if [[ "$2" == "$HOME/Library/Containers/dev.example.test" && -e "$2/Data/extra" ]]; then /bin/mv "$2/Data/extra" "$HOME/rescued"; fi
        """#)
        let run = try makeRun(["clean"], config: "dev_container_prefixes = dev.example\n")
        run.register(task: "clean.dev_containers", level: 3, label: "Test", kb: 24, kind: .cmd, paths: "devc:" + container, manual: true)
        Cleanup.execute(run, 0)
        XCTAssertEqual(run.outcomes.first?.outcome, .cleaned)
        XCTAssertEqual(run.outcomes.first?.kb, 8)
        XCTAssertEqual(run.trashed, 8)
        XCTAssertTrue(exists(home + "/rescued"))
        XCTAssertTrue(exists(home + "/.Trash/dev.example.test/Data/file"))
        XCTAssertTrue(exists(container + "/" + Leftovers.containerMarker))
    }

    func testContainerMoveWithRefusedLinkCountsOnlyMovedData() throws {
        let container = home + "/Library/Containers/dev.example.test"
        write(container + "/Data/file", String(repeating: "x", count: 8192))
        write(container + "/" + Leftovers.containerMarker)
        write("keep", String(repeating: "y", count: 16384))
        try FileManager.default.createSymbolicLink(atPath: container + "/link", withDestinationPath: home + "/keep")
        tool("mdfind", "exit 0")
        let run = try makeRun(["clean"], config: "dev_container_prefixes = dev.example\n")
        run.register(task: "clean.dev_containers", level: 3, label: "Test", kb: 8, kind: .cmd, paths: "devc:" + container, manual: true)
        Cleanup.execute(run, 0)
        Cleanup.execute(run, 0)
        XCTAssertEqual(run.outcomes.map(\.outcome), [.partial, .failed])
        XCTAssertEqual(run.outcomes.map(\.kb), [8, 0])
        XCTAssertEqual(run.trashed, 8)
        XCTAssertEqual(run.freed, 0)
        XCTAssertTrue(exists(home + "/.Trash/dev.example.test/Data/file"))
        XCTAssertTrue(exists(container + "/" + Leftovers.containerMarker))
        XCTAssertTrue(Run.isSymlink(container + "/link"))
        XCTAssertTrue(exists(home + "/keep"))
    }

    func testCleanupRejectsOutOfRangeMeasurements() throws {
        let run = try makeRun(["clean"])
        let cache = home + "/Library/Caches"
        write(cache + "/bad")
        write(cache + "/known", String(repeating: "x", count: 8192))
        tool("du", #"if [[ "$2" == */bad ]]; then printf '9223372036854775807\t%s\n' "$2"; else exec /usr/bin/du "$@"; fi"#)
        let paths = cache + "/bad\n" + cache + "/known"
        XCTAssertEqual(run.kbl(paths), 8)
        XCTAssertNil(run.cleanupKB(paths))
        XCTAssertNil(Size.addingKB(Int64.max / 1024, 1))
        run.register(task: "clean.test", level: 1, label: "Test", kb: 8, kind: .trash, paths: paths)
        Cleanup.execute(run, 0)
        XCTAssertEqual(run.trashed, 8)
        XCTAssertEqual(run.outcomes.first?.kb, 8)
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
