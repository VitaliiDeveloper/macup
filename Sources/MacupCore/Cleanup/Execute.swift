import Darwin
import Foundation

/// exec_cand: one candidate cleaned, after asking again whether its app is open. Every path is checked again right before
/// it goes: a symlink is never followed or removed, and nothing safe_path refuses is touched.
extension Cleanup {
    /// partial: some chat sessions of the item were in use and stay. gone: a --pick key no item has any more.
    public enum Outcome: String { case cleaned, partial, skipped, failed, gone }

    static func execute(_ run: Run, _ index: Int) {
        let key = run.candidates.list[index].key
        run.outcomes.append((key, clean(run, index)))
    }

    private static func clean(_ run: Run, _ index: Int) -> Outcome {
        let candidate = run.candidates.list[index], out = run.out
        let size = Size.hum(candidate.kb ?? 0)
        run.measure.forget()
        if running(run, candidate.proc) || openIn(run.shell, candidate.open) {
            out.info("%s: %s — skipped while the app is open", candidate.label, size)
            run.skipped.append("\(candidate.label) (\(size))")
            return .skipped
        }
        var paths = Bash.lines(candidate.paths)
        var kept = false
        if candidate.perPathBusy {
            let all = paths.count
            paths = idleSessions(run, candidate.label, paths)
            if paths.isEmpty { return .skipped }
            kept = paths.count < all
        }
        out.step("%s", candidate.label)
        var before: Int64 = 0, after: Int64 = 0
        switch candidate.kind {
        case .empty:
            before = run.kbl(candidate.paths)
            for folder in paths where Run.isDirectory(folder) && !Run.isSymlink(folder) && run.safePaths.allows(folder) {
                // find … | while read -r: a name with a line break in it falls apart into paths that are not there or refused
                let entries = run.shell.capture(["find", folder, "-mindepth", "1", "-maxdepth", "1"]).output
                for entry in Bash.lines(entries) where !entry.isEmpty { _ = delete(run, entry) }
            }
            after = run.kbl(candidate.paths)
        case .rm, .trash:
            // a session candidate can hold thousands of paths: one du each would take minutes
            func size() -> Int64 { candidate.perPathBusy ? Size.kbMany(paths) : run.kbl(candidate.paths) }
            before = size()
            var refused = false
            for path in paths where !path.isEmpty {
                let done = candidate.kind == .trash ? moveToTrash(run, path, native: candidate.perPathBusy) : delete(run, path)
                if !done { refused = true }
            }
            after = size()
            // never "cleaned" for something macup would not touch
            if refused, after >= before {
                out.err("%s: nothing removed, the path is outside what macup may delete (see the report)", candidate.label)
                return .failed
            }
            // a removal that macOS refused (a locked file): a failure, never "cleaned"
            if paths.contains(where: { !$0.isEmpty && access($0, F_OK) == 0 && !Run.isSymlink($0) && run.safePaths.allows($0) }) {
                out.err("%s: could not remove all of it (see the report)", candidate.label)
                return .failed
            }
        case .cmd:
            if !candidate.measureDir.isEmpty { before = run.kbl(candidate.measureDir) }
            let stray = candidate.task == Strays.task
            let result = stray ? Strays.stop(run, candidate.paths, label: candidate.label) : runKey(run, candidate.paths)
            if result.status == 2 { return .skipped }   // skipped; runKey said why
            guard result.status == 0 else {
                out.err("%s: failed (see the report)", candidate.label)
                return .failed
            }
            if stray {
                run.stopped += 1
                out.ok("%s: stopped", candidate.label)
                return .cleaned
            }
            if !candidate.measureDir.isEmpty { after = run.kbl(candidate.measureDir) }
            if let freed = result.freed { before = freed; after = 0 }
        }
        // the report after a --pick must not count chats that just went
        if candidate.perPathBusy { run.aiChats = nil }
        let freed = max(0, before - after)
        run.didClean = true
        // the Trash still holds it: nothing is freed until it is emptied
        if candidate.movesToTrash {
            run.trashed += freed
            out.ok("%s: moved %s to the Trash", candidate.label, Size.hum(freed))
            return kept ? .partial : .cleaned
        }
        run.freed += freed
        if freed >= 1024 { out.ok("%s: freed %s", candidate.label, Size.hum(freed)) } else { out.ok("%s: cleaned", candidate.label) }
        return kept ? .partial : .cleaned
    }

    /// The paths of sessions not in use: a session modified in the last day, with a file open, whose `claude` runs, or that
    /// Claude.app shows again since the pick was offered, stays whole.
    static func idleSessions(_ run: Run, _ label: String, _ paths: [String]) -> [String] {
        let open = SessionBusy.openPaths(openFiles(run.shell)), now = Date(), live = SessionBusy.live(home: run.env.home)
        let records = currentRecords(run, live: live ?? [], now: now), visible = records.visibleIDs(), running = Set((live ?? []).map(\.id))
        var busy = Set<String>()
        for (id, group) in Dictionary(grouping: paths.filter { !$0.isEmpty }, by: { SessionBusy.sessionID(of: $0) ?? $0 })
        where !records.readable || live == nil || running.contains(id) || visible.contains(id) || SessionBusy.busy(group, open: open, now: now) {
            busy.insert(id)
        }
        guard !busy.isEmpty else { return paths }
        run.out.info("%s: %s sessions kept — in use, changed in the last day, shown in Claude.app, or holding a memory file", label, String(busy.count))
        run.skipped.append("\(label) (\(run.out.i18n.format("%s sessions kept", args: [String(busy.count)])))")
        return paths.filter { !busy.contains(SessionBusy.sessionID(of: $0) ?? $0) }
    }

    /// Claude.app's records as they are now; one read serves the candidates of one pick, since it takes seconds.
    static func currentRecords(_ run: Run, live: [LiveSession], now: Date) -> AppRecords {
        if let cached = run.executeRecords, now.timeIntervalSince(cached.at) < 30 { return cached.records }
        let records = AppRecords.load(run, transcriptIDs: ClaudeProjects.transcriptIDs(home: run.env.home), live: live, now: now)
        run.executeRecords = (now, records)
        return records
    }

    /// `del`: false only when safe_path refused the path (the report says so).
    static func delete(_ run: Run, _ path: String) -> Bool {
        if Run.isSymlink(path) || access(path, F_OK) != 0 { return true }
        guard run.safePaths.allows(path) else {
            run.log.append("macup refused to delete: \(path)\n")
            return false
        }
        _ = run.shell.tl(0, ["rm", "-rf", path], stderr: .file(run.log.raw))
        return true
    }

    /// `to_trash_path`: checked like `delete`, then moved into the Trash under a free name.
    static func moveToTrash(_ run: Run, _ path: String, native: Bool = false) -> Bool {
        if Run.isSymlink(path) || access(path, F_OK) != 0 { return true }
        guard run.safePaths.allows(path) else {
            run.log.append("macup refused to move: \(path)\n")
            return false
        }
        let target = freeTrashName(run, trashName(path))
        // two processes per path are too slow for thousands of chat paths; mv still moves what rename cannot (another disk)
        if native, mkdir(run.env.home + "/.Trash", 0o700) == 0 || errno == EEXIST, rename(path, target) == 0 { return true }
        _ = run.shell.tl(0, ["mkdir", "-p", run.env.home + "/.Trash"])
        _ = run.shell.tl(0, ["mv", path, target], stderr: .file(run.log.raw))
        return true
    }

    static func trashName(_ path: String) -> String {
        var scalars = Substring(path).unicodeScalars
        while scalars.count > 1, scalars.last == "/" { scalars.removeLast() }
        if let slash = scalars.lastIndex(of: "/"), scalars.count > 1 { scalars = scalars[scalars.index(after: slash)...] }
        return Bash.substitution(String(scalars))
    }

    /// `~/.Trash/<name>`, or `<name> 2`, `<name> 3`… while that is taken (a dangling link takes it too).
    static func freeTrashName(_ run: Run, _ name: String) -> String {
        var target = "\(run.env.home)/.Trash/\(name)", number = 2
        while access(target, F_OK) == 0 || Run.isSymlink(target) {
            target = "\(run.env.home)/.Trash/\(name) \(number)"
            number += 1
        }
        return target
    }
}
