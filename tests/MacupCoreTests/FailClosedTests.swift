@testable import MacupCore
import XCTest

/// A tool that could not answer keeps what it was asked about.
final class FailClosedTests: AIChatsTestCase {
    func tool(_ name: String, _ script: String) {
        write("bin/" + name, "#!/bin/bash\n" + script + "\n")
        chmod(home + "/bin/" + name, 0o755)
    }

    func testTrashMovesNeedSearchAndWriteButNotReadPermission() throws {
        let run = try makeRun()
        let trash = home + "/.Trash"
        folder(".Trash/Container")
        for directory in [trash, trash + "/Container"] {
            XCTAssertEqual(chmod(directory, 0o300), 0)
            defer { chmod(directory, 0o700) }
            let descriptor = open(directory, O_RDONLY | O_DIRECTORY)
            if descriptor >= 0 { close(descriptor) }
            XCTAssertEqual(descriptor, -1)
            write("Library/Caches/item")
            XCTAssertTrue(run.safePaths.move(home + "/Library/Caches/item", to: directory + "/item"))
            XCTAssertTrue(exists(directory + "/item"))
        }
    }

    func testPartialFindListsCandidatesButCannotProveAbsence() throws {
        tool("find", #"printf 'good\0bad\nname\0'; exit 1"#)
        let run = try makeRun()
        XCTAssertEqual(Cleaners.find(run, [home]), "good")
        XCTAssertNil(Cleaners.findPaths(run, [home]))
        XCTAssertFalse(Cleaners.foundNone(run, [home]))
    }

    func testNoVersionFoldersSkipPinWarnings() throws {
        write("Projects/broken/package.json", "{")
        let run = try makeRun()
        Cleaners.oldVersions(run)
        XCTAssertTrue(run.out.warnings.isEmpty)
    }

    func testSkippedOldVersionsExplainThePinFailure() throws {
        folder(".pyenv/versions")
        let run = try makeRun()
        write("Projects/broken/package.json", "{")
        Cleaners.oldVersions(run)
        XCTAssertTrue(run.candidates.list.isEmpty)
        XCTAssertTrue(run.out.warnings.contains { $0.contains("clean.old_versions") && $0.contains("invalid JSON") && $0.contains("Projects/broken/package.json") })
    }

    func testGitDiscoveryStoppingAtMountPointIsNotATrackedFolder() throws {
        tool("git", """
        echo 'fatal: not a git repository (or any parent up to mount point /Volumes/Projects)'
        echo 'Stopping at filesystem boundary (GIT_DISCOVERY_ACROSS_FILESYSTEM not set).'
        exit 128
        """)
        XCTAssertFalse(Cleaners.tracked(try makeRun(), home))
    }

    func testGitFailureCannotProveFolderIsUntracked() throws {
        let run = try makeRun()
        for script in ["exit 1", "exit 128", "echo 'not a git repository (or any file)'"] {
            tool("git", script)
            XCTAssertTrue(Cleaners.tracked(run, home), script)
        }
        tool("git", "exit 0")
        XCTAssertFalse(Cleaners.tracked(run, home))
    }

    func testFailedCleanupCannotClaimSuccessFromBrewOutput() throws {
        tool("brew", "echo 'freed approximately 10MB'\nexit 2")
        let result = Cleanup.runKey(try makeRun(), "brew")
        XCTAssertEqual(result.status, 1)
        XCTAssertNil(result.freed)
    }

    func testIncompleteSortKeepsVersions() throws {
        let rows = ["20 20.1.0 v20.1.0", "20 20.2.0 v20.2.0", "20 20.3.0 v20.3.0"]
        for script in ["cat\nexit 1", "head -n 2"] {
            tool("sort", script)
            XCTAssertEqual(Cleaners.olderOfEachLine(try makeRun(), rows), [])
        }
    }

    func testProjectVersionLinkProtectsPin() throws {
        write("Projects/app/pin", "3.11.1")
        let link = home + "/Projects/app/.python-version"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: "pin")
        XCTAssertTrue(try XCTUnwrap(Cleaners.pinSources(makeRun())).contains("3.11.1"))
    }

    func testBrokenPinAndLinkedVirtualEnvironmentsAreKept() throws {
        for link in ["Projects/app/.python-version", ".pyenv/versions/3.11.1/envs"] {
            folder((link as NSString).deletingLastPathComponent)
            try FileManager.default.createSymbolicLink(atPath: home + "/" + link, withDestinationPath: "missing")
        }
        XCTAssertNil(Cleaners.pinSources(try makeRun()))
        XCTAssertTrue(Cleaners.hasEntries(home + "/.pyenv/versions/3.11.1/envs"))
    }

    func testOnlyNodeRuntimeFieldsPinPackageVersions() throws {
        write("Projects/app/package.json", """
        {"engines":{"node":
        "20.4.0"},"dependencies":{"node":"18.1.0"},"volta":{"node":"22.1.0"}}
        """)
        let run = try makeRun()
        let pins = try XCTUnwrap(Cleaners.pinSources(run))
        XCTAssertTrue(pins.contains("20.4.0"))
        XCTAssertTrue(pins.contains("22.1.0"))
        XCTAssertFalse(pins.contains("18.1.0"))
        write("Projects/broken/package.json", "{")
        XCTAssertNil(Cleaners.pinSources(run))
    }

    func testBrowserNameWithSpacesNeverSelectsASibling() throws {
        for name in ["mac arm-1", "mac arm-2", "1"] {
            write(".cache/puppeteer/chrome/" + name + "/binary")
        }
        let run = try makeRun()
        Cleaners.playwright(run)
        XCTAssertTrue(run.candidates.list.isEmpty)
    }

    func testPinScanLimitIncludesExactlyTwoThousandFiles() throws {
        folder("Projects")
        write("pin", "3.10.1")
        let run = try makeRun()
        for count in [2000, 2001] {
            tool("find", #"[[ "$*" == *package.json* ]] && exit 0; for index in {1..\#(count)}; do printf '%s/pin\0' "$HOME"; done"#)
            let pins = Cleaners.pinSources(run)
            if count == 2000 {
                XCTAssertEqual(try XCTUnwrap(pins).split(separator: "\n").count, count)
            } else {
                XCTAssertNil(pins)
                XCTAssertTrue(run.out.warnings.contains { $0.contains("2000") && $0.contains("/pin") })
            }
        }
    }

    func testVersionSelectionWithSpacesAndUnicodeInProjectPath() throws {
        write("Projects/Мій проєкт 🧪/.nvmrc", "20.1.0")
        for version in ["20.1.0", "20.2.0", "20.10.0"] {
            write(".nvm/versions/node/v" + version + "/bin/node")
        }
        let run = try makeRun()
        Cleaners.oldVersions(run)
        XCTAssertEqual(run.candidates.list.map(\.paths), [home + "/.nvm/versions/node/v20.2.0"])
    }

    func testHistoryTrimKeepsSymlinkTarget() throws {
        let environment = try Env(["HOME": home, "TMPDIR": home])
        let contents = "one\ntwo\nthree\n"
        write("original", contents)
        try FileManager.default.createDirectory(atPath: environment.stateDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: environment.history, withDestinationPath: home + "/original")
        Tidy.trim(environment.history, keep: 1, env: environment)
        XCTAssertEqual(try String(contentsOfFile: home + "/original", encoding: .utf8), contents)
    }

    func testAppWithLineBreakIsOnePath() throws {
        folder("Apps/Multi\nLine.app")
        let found = Files.find(try makeRun(), [home + "/Apps", "-name", "*.app"])
        XCTAssertEqual(found.lines, [home + "/Apps/Multi\nLine.app"])
    }

    func testPartialOpenFilesListingIsUnknown() throws {
        tool("lsof", "echo p1\nexit 1")
        XCTAssertNil(Cleanup.openFiles(try makeRun().shell))
    }

    func testPgrepThatFailsCountsAsRunning() throws {
        tool("pgrep", "exit 3")
        XCTAssertTrue(Cleanup.running(try makeRun(), "anything"))
        tool("pgrep", "exit 1")
        XCTAssertFalse(Cleanup.running(try makeRun(), "anything"))
        XCTAssertFalse(Cleanup.running(try makeRun(), ""), "no pattern: nothing to wait for")
    }

    /// Edit backups go only once no transcript names their session: a project folder reached through a link, or one find
    /// cannot read, may hold it.
    func testEditBackupsOfAnUnseenTranscriptStay() throws {
        let kept = Self.uuid(), gone = Self.uuid()
        session(cwd: home + "/Projects/a")
        for id in [kept, gone] {
            write(".claude/file-history/\(id)/edit")
            age(home + "/.claude/file-history/\(id)", days: 10)
        }
        write("elsewhere/\(kept).jsonl", "{}\n")
        try FileManager.default.createSymbolicLink(atPath: projects + "/-linked", withDestinationPath: home + "/elsewhere")
        func backups() throws -> String {
            let run = try makeRun()
            Cleaners.aiTools(run)
            return run.candidates.list.filter { $0.label.hasPrefix("Claude Code edit backups") }.map(\.paths).joined()
        }
        XCTAssertEqual(try backups(), home + "/.claude/file-history/" + gone)
        folder(".claude/projects/-locked")
        chmod(projects + "/-locked", 0)
        defer { chmod(projects + "/-locked", 0o755) }
        XCTAssertEqual(try backups(), "", "a folder find could not read may hold any transcript")
    }

    /// With the apps not all seen, no vendor counts as gone and no folder as free: data of a deleted app is never offered.
    func testAppsFindCouldNotReadKeepEveryVendor() throws {
        folder("Apps/Locked")
        let run = try makeRun()
        let state = Leftovers.state(run)
        Leftovers.scanApps(run, state)
        XCTAssertFalse(Leftovers.vendorInstalled(state, "com.gone"))
        chmod(home + "/Apps/Locked", 0)
        defer { chmod(home + "/Apps/Locked", 0o755) }
        Leftovers.scanApps(run, state)
        XCTAssertTrue(Leftovers.vendorInstalled(state, "com.gone"))
        folder("Library/Application Support/Gone")
        XCTAssertTrue(Leftovers.held(run, state, Leftovers.Taken(apps: [], apple: []), home + "/Library/Application Support/Gone"))
    }

    func testParentReplacementCannotRedirectRemoval() throws {
        let run = try makeRun(["clean"])
        write("Library/Caches/App/item")
        write("Documents/item")
        tool("rm", """
        set -e
        mv "$HOME/Library/Caches/App" "$HOME/original"
        ln -s "$HOME/Documents" "$HOME/Library/Caches/App"
        exec /bin/rm "$@"
        """)
        XCTAssertTrue(run.safePaths.remove(home + "/Library/Caches/App/item", shell: run.shell, stderr: .inherit))
        XCTAssertTrue(exists(home + "/Documents/item"))
        XCTAssertFalse(exists(home + "/original/item"))
        XCTAssertFalse(run.safePaths.remove(home + "/Library/Caches/App/item", shell: run.shell, stderr: .inherit))
    }

    func testTrashMoveNeverReplacesAnExistingNameOrFollowsALink() throws {
        let run = try makeRun()
        let source = home + "/Library/Caches/item"
        write(source, "source")
        write(".Trash/item", "original")
        XCTAssertFalse(run.safePaths.move(source, to: home + "/.Trash/item"))
        XCTAssertEqual(try String(contentsOfFile: home + "/.Trash/item", encoding: .utf8), "original")
        try FileManager.default.createSymbolicLink(atPath: home + "/.Trash/link", withDestinationPath: home + "/Library")
        XCTAssertFalse(run.safePaths.move(source, to: home + "/.Trash/link/item"))
        XCTAssertTrue(exists(source))
        XCTAssertFalse(exists(home + "/Library/item"))
    }

    func testCleanupRefusesIntermediateLinksAtRegistrationAndExecution() throws {
        let run = try makeRun(["clean"])
        let cache = home + "/.bun/install/cache"
        write("Documents/cache/keep", String(repeating: "x", count: 6 * 1024 * 1024))
        folder(".bun")
        try FileManager.default.createSymbolicLink(atPath: home + "/.bun/install", withDestinationPath: home + "/Documents")
        Cleanup.registerFolder(run, task: "clean.bun", level: 1, label: "Bun", path: cache, busy: "")
        XCTAssertTrue(run.candidates.list.isEmpty)
        for kind in [Candidate.Kind.empty, .rm, .trash] {
            run.register(task: "clean.test", level: 1, label: "Cache", kb: 6144, kind: kind, paths: cache)
            Cleanup.execute(run, run.candidates.list.count - 1)
            XCTAssertEqual(run.outcomes.last?.reason, .outside)
            XCTAssertTrue(exists(home + "/Documents/cache/keep"))
        }
        Leftovers.state(run).allow = cache + "\n"
        XCTAssertNil(Leftovers.toTrash(run, cache))
        XCTAssertTrue(exists(home + "/Documents/cache/keep"))
    }

    func testNewlinesNeverTurnNamesIntoOtherTargets() throws {
        let run = try makeRun(["clean"])
        let logs = home + "/Library/Logs"
        write("Library/Logs/recent", String(repeating: "x", count: 2 * 1024 * 1024))
        write("Library/Logs/recent\r\nold")
        age(logs + "/recent\r\nold", days: 40)
        write("Library/Logs/recent\nold")
        age(logs + "/recent\nold", days: 40)
        write("Library/Logs/plain", String(repeating: "x", count: 2 * 1024 * 1024))
        age(logs + "/plain", days: 40)
        Cleaners.logs(run)
        XCTAssertEqual(run.candidates.list.map(\.paths), [logs + "/plain"])
        write(".Trash/Backups/keep")
        write(".Trash/Backups\nother")
        run.register(task: "clean.test", level: 1, label: "Trash", kb: 8, kind: .empty, paths: home + "/.Trash")
        Cleanup.execute(run, run.candidates.list.count - 1)
        XCTAssertTrue(exists(home + "/.Trash/Backups/keep"))
        XCTAssertTrue(exists(home + "/.Trash/Backups\nother"))
    }

    func testFailedFindCannotEmptyFolderOrProveItIsSafe() throws {
        tool("find", #"printf '%s/keep\0' "$1"; exit 1"#)
        let run = try makeRun(["clean"])
        write("Library/Caches/App/keep")
        run.register(task: "clean.test", level: 1, label: "App", kb: 4, kind: .empty, paths: home + "/Library/Caches/App")
        Cleanup.execute(run, 0)
        XCTAssertEqual(run.outcomes.first?.outcome, .failed)
        XCTAssertTrue(exists(home + "/Library/Caches/App/keep"))
        folder("Projects")
        XCTAssertNil(Cleaners.pinSources(run))
        XCTAssertTrue(run.out.warnings.contains { $0.contains("incomplete scan") && $0.contains("Projects") })
    }

    func testFailedAccessAndRemovalNeverCountAsCleaned() throws {
        let run = try makeRun(["clean"])
        write("Library/Caches/App/keep")
        let folder = home + "/Library/Caches/App"
        chmod(folder, 0)
        defer { chmod(folder, 0o755) }
        run.register(task: "clean.test", level: 1, label: "App", kb: 4, kind: .rm, paths: folder + "/keep")
        Cleanup.execute(run, 0)
        XCTAssertEqual(run.outcomes.first?.outcome, .failed)
        chmod(folder, 0o755)
        tool("rm", #"/bin/rm "$2"; exit 1"#)
        Cleanup.execute(run, 0)
        XCTAssertNotEqual(run.outcomes.last?.outcome, .cleaned)
    }

    func testPartialRemovalCountsOnlyWhatWent() throws {
        tool("rm", #"[[ "$2" == */keep ]] && exit 1; exec /bin/rm "$@""#)
        let run = try makeRun(["clean"])
        let folder = home + "/Library/Caches/App"
        write("Library/Caches/App/keep")
        write("Library/Caches/App/free", String(repeating: "x", count: 8192))
        run.register(task: "clean.test", level: 1, label: "App", kb: 12, kind: .rm, paths: folder + "/keep\n" + folder + "/free")
        Cleanup.execute(run, 0)
        XCTAssertEqual(run.outcomes.first?.outcome, .failed)
        XCTAssertEqual(run.out.errors, 1)
        XCTAssertEqual(run.freed, 8)
        XCTAssertTrue(exists(folder + "/keep"))
        XCTAssertFalse(exists(folder + "/free"))
    }

    func testSystemTrashRejectsAnotherVolumeBeforeInvokingSudo() throws {
        let run = try makeRun()
        tool("sudo", #"echo "$*" > "$HOME/sudo.log"; exit 1"#)
        guard run.shell.which("sudo") == home + "/bin/sudo" else { return XCTFail("Missing fake sudo") }
        // A pipe in devfs gives us a different device without mounting a volume.
        let channel = Pipe()
        let source = "/dev/fd/\(channel.fileHandleForReading.fileDescriptor)"
        Leftovers.state(run).allow = source + "\n"
        withExtendedLifetime(channel) {
            XCTAssertNil(Leftovers.toTrash(run, source, sudo: true))
        }
        XCTAssertFalse(exists(home + "/sudo.log"))
        let log = try String(contentsOfFile: run.log.raw, encoding: .utf8)
        XCTAssertTrue(log.contains(String(cString: strerror(EXDEV))), log)
    }

    func testSudoPreviewIncludesOwnershipOfTheFreeTrashName() throws {
        let run = try makeRun()
        write(".Trash/com.example.helper.plist")
        let orphan = Leftovers.Orphan(plist: home + "/SysLib/LaunchDaemons/com.example.helper.plist", label: "com.example.helper",
                                      program: "", reason: .missing, system: true, vendor: "com.example", name: "Example")
        let commands = Leftovers.sudoCommands(run, orphan)
        XCTAssertTrue(commands.contains { $0.hasPrefix("sudo chown -R -P -h \(getuid()) ") && $0.contains(".Trash/com.example.helper.plist 2") })
    }
}
