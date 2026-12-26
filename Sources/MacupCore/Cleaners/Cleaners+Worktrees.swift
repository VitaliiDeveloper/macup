import Darwin
import Foundation

struct DoneWorktree {
    let branch: String
    let head: String
    let since: String
}

/// Worktrees Claude Code made in `<repo>/.claude/worktrees` that are done with. Only on a pick, to the Trash. The branch stays,
/// and git keeps its record of the worktree until `git worktree prune`, so one put back from the Trash works again.
extension Cleaners {
    static let worktreeTask = "clean.ai_worktrees"
    static let worktreeIdleDays = 7.0

    static func aiWorktrees(_ run: Run) {
        guard run.taskAllowed(worktreeTask), run.shell.have("git") else { return }
        let folders = run.safePaths.projectRoots().flatMap { root in
            Bash.lines(find(run, [root, "-maxdepth", "5", "-type", "d", "-path", "*/.claude/worktrees", "-prune"])).filter { !$0.isEmpty }
        }.flatMap { holder in (sortedNames(holder) ?? []).map { holder + "/" + $0 } }
        guard !folders.isEmpty else { return }
        let scan = AIChatScan.load(run), files = Cleanup.openFiles(run.shell)
        for folder in folders {
            guard let done = doneWorktree(run, folder, records: scan.records, live: scan.live, files: files) else { continue }
            run.register(task: worktreeTask, level: 3,
                         label: format(run, "Claude Code worktree already merged: %s (%s, idle since %s)", run.env.paths.tildify(folder), done.branch, done.since),
                         kb: run.kbl(folder), kind: .cmd, paths: "wt:" + folder, keySource: "wt|\(folder)|\(done.head)", manual: true)
        }
    }

    /// Asked again right before it goes: the check may be minutes old.
    static func removeWorktree(_ run: Run, _ folder: String) -> Cleanup.KeyResult {
        let before = run.cleanupKB(folder, missingIsZero: false)
        let live = SessionBusy.live(home: run.env.home), records = Cleanup.currentRecords(run, live: live ?? [], now: Date())
        guard doneWorktree(run, folder, records: records, live: live, files: Cleanup.openFiles(run.shell)) != nil else {
            run.out.info("%s: kept — changed, in use or shown in Claude.app since the check", run.env.paths.tildify(folder))
            return (2, nil)
        }
        guard let target = Cleanup.moveToTrash(run, folder), run.safePaths.pathStatus(folder) == ENOENT else { return (1, nil) }
        // until then git keeps the branch checked out there: no switch to it, no branch -d
        let repo = Measure.parent(Measure.parent(Measure.parent(folder)))
        run.out.info("%s: once you will not put it back, git forgets it with: git -C %s worktree prune", run.env.paths.tildify(folder), "'" + repo.replacingOccurrences(of: "'", with: "'\\''") + "'")
        return (0, run.trashedKB(target, upTo: before))
    }

    /// A worktree of the repository two folders up with nothing uncommitted, its HEAD already in another branch, untouched by git
    /// for a week, and no session Claude.app shows or program running in it. nil for anything in doubt.
    static func doneWorktree(_ run: Run, _ folder: String, records: AppRecords, live: [LiveSession]?, files: [String]?) -> DoneWorktree? {
        let repo = Measure.parent(Measure.parent(Measure.parent(folder)))
        guard run.safePaths.worktreePath(folder), realFolder(folder), records.readable, live != nil, let files else { return nil }
        // the .git file must name the repository's own record of this worktree
        guard let link = Bash.regularFileContents(folder + "/.git").map({ String(decoding: $0, as: UTF8.self) }), link.hasPrefix("gitdir: ") else { return nil }
        let admin = String(link.dropFirst(8)).trimmingCharacters(in: .whitespacesAndNewlines)
        // git writes it with links resolved (/private/var for /var)
        guard Bash.starts(admin, PythonPath.realpath(repo) + "/.git/worktrees/"), !Bash.holds(admin, "/../"), realFolder(admin) else { return nil }
        // locked with `git worktree lock`, or a merge, rebase, cherry-pick, revert or bisect halfway
        let halfway = ["locked", "MERGE_HEAD", "rebase-merge", "rebase-apply", "CHERRY_PICK_HEAD", "REVERT_HEAD", "BISECT_LOG"]
        if halfway.contains(where: { exists(admin + "/" + $0) }) { return nil }
        // HEAD's log is written on every checkout, commit and reset there, first when the worktree is made
        var log = stat()
        guard lstat(admin + "/logs/HEAD", &log) == 0, Double(log.st_mtimespec.tv_sec) < Date().timeIntervalSince1970 - worktreeIdleDays * 86400 else { return nil }
        // lsof gives paths with links resolved; the records keep them as the session was started
        let names = Set([folder, PythonPath.realpath(folder)])
        func inside(_ path: String?) -> Bool { path.map { path in names.contains { path == $0 || Bash.starts(path, $0 + "/") } } ?? false }
        if records.sessions.contains(where: { !$0.archived && (inside($0.cwd) || inside($0.originCwd)) }) { return nil }
        // lsof gives a working folder as the folder itself
        if files.contains(where: { $0.hasPrefix("n") && inside(String($0.dropFirst())) }) { return nil }
        // untracked files count; ignored ones (.env.local) go along, which is why this goes to the Trash
        // fsmonitor would start a daemon in the worktree: a check leaves nothing behind, and the pick would then find it in use
        let git = ["git", "--no-optional-locks", "-c", "core.fsmonitor=false", "-C", folder]
        let status = outputAndErrors(run, git + ["status", "--porcelain", "--untracked-files=all"])
        guard status.status == 0, status.output.isEmpty else { return nil }
        let head = Checks.output(run, git + ["rev-parse", "--verify", "-q", "HEAD"]), symbolic = run.shell.capture(git + ["symbolic-ref", "-q", "HEAD"], stdin: .inherit)
        // 1 is a detached HEAD; anything else left its own branch unnamed, and every worktree would look merged into it
        guard !head.isEmpty, symbolic.status <= 1 else { return nil }
        let own = Bash.substitution(symbolic.output)
        // merged, or nothing ever committed there; a squash merge leaves HEAD in no other branch, so it is never offered
        let short = own.hasPrefix("refs/heads/") ? String(own.dropFirst(11)) : ""
        let holders = Bash.lines(Checks.output(run, git + ["for-each-ref", "--contains", head, "--format=%(refname)", "refs/heads", "refs/remotes"])).filter { ref in
            !ref.isEmpty && ref != own && !(!short.isEmpty && Bash.starts(ref, "refs/remotes/") && Bash.ends(ref, "/" + short))
        }
        guard !holders.isEmpty else { return nil }
        return DoneWorktree(branch: short.isEmpty ? String(head.prefix(7)) : short, head: head, since: Run.date("%F", log.st_mtimespec.tv_sec))
    }
}
