@testable import MacupCore
import XCTest

/// clean.ai_worktrees: only a worktree that is merged, clean, idle and no session's, and asked again before it goes.
final class WorktreesTests: AIChatsTestCase {
    var repo: String { home + "/Projects/App" }

    @discardableResult func git(_ arguments: [String], in folder: String? = nil) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-c", "user.name=t", "-c", "user.email=t@t", "-C", folder ?? repo] + arguments
        process.environment = ["HOME": home, "GIT_CONFIG_NOSYSTEM": "1", "PATH": "/usr/bin:/bin"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    /// A repository with one commit on main and a worktree at `.claude/worktrees/<name>` on `claude/<name>`, untouched for 10 days.
    @discardableResult func worktree(_ name: String = "w", idleDays: Double = 10) -> String {
        if !exists(repo + "/.git") {
            write(repo + "/README", "a")
            git(["init", "-q", "-b", "main"])
            git(["add", "."])
            git(["commit", "-q", "-m", "a"])
        }
        let folder = repo + "/.claude/worktrees/" + name
        XCTAssertEqual(git(["worktree", "add", "-q", "-b", "claude/" + name, folder]), 0)
        age(repo + "/.git/worktrees/\(name)/logs/HEAD", days: idleDays)
        return folder
    }

    func offered() throws -> [Candidate] {
        let run = try makeRun()
        Cleaners.aiWorktrees(run)
        return run.candidates.list
    }

    func testMergedCleanIdleWorktreeIsOffered() throws {
        let folder = worktree()
        let found = try offered()
        XCTAssertEqual(found.map(\.paths), ["wt:" + folder])
        let candidate = try XCTUnwrap(found.first)
        XCTAssertEqual(candidate.kind, .cmd)
        XCTAssertEqual(candidate.level, 3)
        XCTAssertFalse(candidate.auto)
        XCTAssertTrue(candidate.visible)
        XCTAssertTrue(candidate.movesToTrash)
        XCTAssertTrue(candidate.label.hasPrefix("Claude Code worktree already merged: ~/Projects/App/.claude/worktrees/w (claude/w, idle since "))
    }

    func testUnfinishedWorktreesAreNotOffered() throws {
        write(worktree("untracked") + "/new.txt")
        write(worktree("changed") + "/README", "b")
        let committed = worktree("committed")
        write(committed + "/x", "x")
        git(["add", "."], in: committed)
        git(["commit", "-q", "-m", "x"], in: committed)
        age(repo + "/.git/worktrees/committed/logs/HEAD", days: 10)
        worktree("fresh", idleDays: 0)
        let locked = worktree("locked")
        git(["worktree", "lock", locked])
        XCTAssertEqual(try offered().map(\.paths), [], "untracked, changed, unmerged, fresh and locked worktrees all stay")
    }

    /// A session just started in a worktree has nothing committed, so it looks merged: the session guards keep it.
    func testWorktreeOfAVisibleSessionStays() throws {
        let shown = worktree("shown"), archived = worktree("archived")
        record(Self.uuid(), archived: false, cwd: shown + "/sub")
        record(Self.uuid(), archived: true, cwd: archived)
        XCTAssertEqual(try offered().map(\.paths), ["wt:" + archived])
    }

    func testWorktreeAProgramWorksInStays() throws {
        let folder = worktree(), resolved = PythonPath.realpath(folder)
        XCTAssertNotEqual(resolved, folder, "the temporary folder is under /var, a link to /private/var")
        write("open-files", resolved + "\n")
        XCTAssertEqual(try offered().map(\.paths), [], "lsof names the working folder with links resolved")
    }

    func testOnlyClaudeWorktreesInProjectFolders() throws {
        folder("Projects")
        let paths = try makeRun().safePaths
        XCTAssertTrue(paths.worktreePath(repo + "/.claude/worktrees/w-1"))
        XCTAssertFalse(paths.worktreePath(home + "/Elsewhere/App/.claude/worktrees/w"))
        XCTAssertFalse(paths.worktreePath(repo + "/.worktrees/w"))
        XCTAssertFalse(paths.worktreePath(repo + "/.claude/worktrees/../w"))
        XCTAssertFalse(paths.worktreePath(repo + "/.claude/worktrees/a b"))
        XCTAssertFalse(paths.worktreePath(repo + "/.claude/worktrees"))
        folder("Projects/Linked/.claude")
        try FileManager.default.createSymbolicLink(atPath: home + "/Projects/Linked/.claude/worktrees", withDestinationPath: home + "/Elsewhere")
        XCTAssertFalse(paths.worktreePath(home + "/Projects/Linked/.claude/worktrees/w"))
    }

    /// The last check before rm: a build folder in a worktree, nothing else in a hidden folder.
    func testGateTakesOnlyBuildFoldersInWorktrees() throws {
        let claude = repo + "/.claude"
        for project in ["/worktrees/w", "/other", "/worktrees/w/.claude/other"] { write(claude + project + "/Package.swift") }
        write(claude + "/worktrees/w/sub/package.json")
        let paths = try makeRun().safePaths
        XCTAssertTrue(paths.allows(claude + "/worktrees/w/.build"))
        XCTAssertTrue(paths.allows(claude + "/worktrees/w/sub/node_modules"))
        for path in ["/other/.build", "/node_modules", "/worktrees/node_modules", "/worktrees/w/src", "/worktrees/w/.config/x/node_modules",
                     "/worktrees/w/.claude/other/.build", "/worktrees/a b/node_modules", "/worktrees/w/../../node_modules"] {
            XCTAssertFalse(paths.allows(claude + path), path)
        }
    }

    func testPickMovesItToTheTrashAndKeepsTheBranch() throws {
        let folder = worktree()
        let run = try makeRun()
        Cleaners.aiWorktrees(run)
        XCTAssertEqual(Cleanup.runKey(run, "wt:" + folder).status, 0)
        XCTAssertFalse(exists(folder))
        XCTAssertTrue(exists(home + "/.Trash/w/README"))
        XCTAssertEqual(git(["rev-parse", "--verify", "-q", "claude/w"]), 0)
        XCTAssertTrue(printed(run).contains("worktree prune"))
        // put back where it was, it is a worktree again
        try FileManager.default.moveItem(atPath: home + "/.Trash/w", toPath: folder)
        XCTAssertEqual(git(["status"], in: folder), 0)
    }

    func testPickCountsOnlyWhatReachedTheWorktreeTrashDestination() throws {
        let folder = worktree()
        write(repo + "/.git/info/exclude", "extra\n")
        write(folder + "/extra", String(repeating: "x", count: 65536))
        let run = try makeRun(["clean"])
        Cleaners.aiWorktrees(run)
        let index = try XCTUnwrap(run.candidates.list.firstIndex { $0.paths == "wt:" + folder })
        write("bin/du", #"""
        #!/bin/bash
        /usr/bin/du "$@" || exit 1
        if [[ "$2" == "$HOME/Projects/App/.claude/worktrees/w" ]]; then /bin/mv "$2/extra" "$HOME/rescued"; fi
        """#)
        XCTAssertEqual(chmod(home + "/bin/du", 0o755), 0)
        Cleanup.execute(run, index)
        XCTAssertTrue(exists(home + "/rescued"))
        XCTAssertTrue(exists(home + "/.Trash/w/README"))
        XCTAssertEqual(run.outcomes.first?.outcome, .cleaned)
        XCTAssertEqual(run.trashed, Size.walk(home + "/.Trash/w").kb)
        XCTAssertEqual(run.freed, 0)
    }

    func testRangesAndLevelsNeverTakeAWorktree() throws {
        worktree()
        let run = try makeRun()
        Cleaners.aiWorktrees(run)
        let list = [Candidate(task: "clean.x", level: 1, auto: true, label: "x", kb: 2048, kind: .rm, paths: "/x", proc: "", measureDir: "", open: "",
                              info: "", key: "x")] + run.candidates.list
        let i18n = I18n(lang: .en, translations: [:])
        XCTAssertEqual(Pick.choose("1-2", list, i18n), [0])
        XCTAssertEqual(Pick.choose("aggressive", list, i18n), [0])
        XCTAssertEqual(Pick.choose("2", list, i18n), [1])
        XCTAssertEqual(Pick.choose("2-2", list, i18n), [1])
    }

    /// Without its branch name every worktree would look merged into its own branch.
    func testGitThatCannotNameTheBranchKeepsIt() throws {
        let folder = worktree()
        write("bin/git", "#!/bin/bash\nfor a; do [ \"$a\" = symbolic-ref ] && exit 128; done\nexec /usr/bin/git \"$@\"\n")
        chmod(home + "/bin/git", 0o755)
        XCTAssertEqual(try offered().map(\.paths), [])
        try FileManager.default.removeItem(atPath: home + "/bin/git")
        XCTAssertEqual(try offered().map(\.paths), ["wt:" + folder])
    }

    func testPickAsksAgain() throws {
        let folder = worktree()
        let run = try makeRun()
        Cleaners.aiWorktrees(run)
        XCTAssertEqual(run.candidates.list.count, 1)
        write(folder + "/late.txt")
        XCTAssertEqual(Cleanup.runKey(run, "wt:" + folder).status, 2)
        XCTAssertTrue(exists(folder + "/late.txt"))
    }
}
