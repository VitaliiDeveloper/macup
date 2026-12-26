import Darwin
import Foundation

/// exec_cand: one candidate cleaned, after asking again whether its app is open. Every path is checked again right before
/// it goes: a symlink is never followed or removed, and nothing safe_path refuses is touched.
extension Cleanup {
    /// partial: some chat sessions of the item were in use and stay. gone: a --pick key no item has any more.
    public enum Outcome: String { case cleaned, partial, skipped, failed, gone }

    /// Why an item stayed. outside: macup never deletes there.
    public enum Reason: String { case open, notAllowed = "not_allowed", outside, failed }

    /// What became of one item a clean was to take.
    public struct ItemOutcome {
        public var key: String
        public var outcome: Outcome
        /// What it freed, or moved to the Trash.
        public var kb: Int64 = 0
        /// nil for a key no item has any more.
        public var action: Candidate.Action?
        public var reason: Reason?
        /// With not_allowed and failed: the first lines the failed command wrote.
        public var detail = ""

        /// Plain --json has the key and the result; --events adds the rest.
        func json(full: Bool) -> String {
            var out = "{\"key\":\"\(JSON.str(key))\",\"result\":\"\(outcome.rawValue)\""
            guard full else { return out + "}" }
            out += ",\"kb\":\(kb)"
            if let action { out += ",\"action\":\"\(action.rawValue)\"" }
            if let reason { out += ",\"reason\":\"\(reason.rawValue)\"" }
            if !detail.isEmpty { out += ",\"detail\":\"\(JSON.text(detail))\"" }
            return out + "}"
        }
    }

    typealias Cleaned = (outcome: Outcome, kb: Int64, reason: Reason?)

    /// With --events each item is said as it starts and ends, and a signal waits for its end: stopped then lists it.
    static func execute(_ run: Run, _ index: Int) {
        Interrupt.stopToolsOnSignal(false)   // a pick after a check: what a clean does is never cut short
        let candidate = run.candidates.list[index]
        guard let events = run.events else {
            let cleaned = clean(run, index)
            run.outcomes.append(ItemOutcome(key: candidate.key, outcome: cleaned.outcome, kb: cleaned.kb, action: candidate.action, reason: cleaned.reason))
            return
        }
        events.send("{\"event\":\"item\",\"key\":\"\(JSON.str(candidate.key))\",\"state\":\"started\"}")
        Interrupt.hold()
        let logged = Files.size(run.log.raw)
        let cleaned = clean(run, index)
        var item = ItemOutcome(key: candidate.key, outcome: cleaned.outcome, kb: cleaned.kb, action: candidate.action, reason: cleaned.reason)
        if cleaned.outcome == .failed, cleaned.reason != .outside {
            item.detail = detail(Files.tail(run.log.raw, from: logged))
            item.reason = reason(detail: item.detail)
        } else if cleaned.reason == .notAllowed {
            item.detail = detail(Files.tail(run.log.raw, from: logged))
        }
        run.outcomes.append(item)
        events.send("{\"event\":\"item\",\"state\":\"done\"," + item.json(full: true).dropFirst())
        Interrupt.release()
    }

    /// The first three lines a failed step wrote to the report's command output, without the commands themselves.
    static func detail(_ log: String) -> String {
        Bash.lines(log).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.hasPrefix("$ ") }.prefix(3).joined(separator: "\n")
    }

    /// macOS refused (a locked file, a folder that needs Full Disk Access), or something else went wrong.
    static func reason(detail: String) -> Reason {
        detail.contains("Operation not permitted") || detail.contains("Permission denied") ? .notAllowed : .failed
    }

    private static func clean(_ run: Run, _ index: Int) -> Cleaned {
        let candidate = run.candidates.list[index], out = run.out
        let size = Size.hum(candidate.kb ?? 0)
        run.measure.forget()
        if running(run, candidate.proc) || openIn(run.shell, candidate.open) {
            out.info("%s: %s — skipped while the app is open", candidate.label, size)
            run.skipped.append("\(candidate.label) (\(size))")
            return (.skipped, 0, .open)
        }
        var paths = Bash.lines(candidate.paths)
        var kept = false
        if candidate.perPathBusy {
            let all = paths.count
            paths = idleSessions(run, candidate.label, paths)
            if paths.isEmpty { return (.skipped, 0, .open) }
            kept = paths.count < all
        }
        out.step("%s", candidate.label)
        var freed: Int64 = 0
        func recordRecovery() {
            let total = candidate.movesToTrash ? run.trashed : run.freed
            guard let sum = Size.addingKB(total, freed) else { freed = 0; return }
            if candidate.movesToTrash { run.trashed = sum } else { run.freed = sum }
        }
        // what safe_path refused stays, and the item is partial: the Trash's Backups or a database in a cache folder is normal
        var refused = false, stayed = false
        switch candidate.kind {
        case .empty, .rm, .trash:
            var removed = false, listed = false
            var movedPaths: [String] = []
            func canRemove(_ path: String, optional: Bool = false) -> Bool {
                let status = run.safePaths.pathStatus(path)
                if status == ENOENT, optional || movedPaths.contains(where: { Bash.starts(path + "/", $0 + "/") }) { return false }
                if status == ELOOP || status == EINVAL || !run.safePaths.allowsLocation(path) {
                    run.log.append("macup refused to remove: \(path)\n")
                    refused = true
                    return false
                }
                guard status == 0 else {
                    run.log.append("\(path): \(String(cString: strerror(status)))\n")
                    stayed = true
                    return false
                }
                return true
            }
            for path in paths where !path.isEmpty {
                let targets: [String]
                if candidate.kind == .empty {
                    guard canRemove(path, optional: true) else { continue }
                    // Even a zero-byte file can disappear while find is starting.
                    let hadContents = FileManager.default.enumerator(atPath: path)?.nextObject() != nil
                    guard Run.isDirectory(path),
                          let entries = Cleaners.findPaths(run, [path, "-mindepth", "1", "-maxdepth", "1"]),
                          entries.allSatisfy({ Cleaners.same(Measure.parent($0), path) }) else {
                        run.log.append("macup could not list: \(path)\n")
                        stayed = true
                        continue
                    }
                    if entries.isEmpty && hadContents {
                        run.log.append("macup found nothing to remove: \(path)\n")
                        stayed = true
                        continue
                    }
                    listed = true
                    targets = entries
                } else {
                    targets = [path]
                }
                // Measure after listing so a sibling that disappeared before find cannot inflate the decrease.
                let before: Int64?
                if candidate.perPathBusy {
                    // A session candidate can hold thousands of paths. One du each would take minutes.
                    let measured = Size.walk(path)
                    before = measured.newest == Int.max ? nil : measured.kb
                } else {
                    before = run.cleanupKB(path, missingIsZero: false)
                }
                guard canRemove(path, optional: candidate.kind == .rm && before == nil) else { continue }
                if candidate.kind == .trash {
                    guard let target = moveToTrash(run, path), run.safePaths.pathStatus(path) == ENOENT else { stayed = true; continue }
                    movedPaths.append(path)
                    removed = true
                    let moved = run.trashedKB(target, upTo: before, session: candidate.perPathBusy)
                    freed = Size.addingKB(freed, moved) ?? freed
                    continue
                }
                var removedHere = false, removedBelow = false, disappeared = false
                for target in targets {
                    let allowed = candidate.kind != .empty || canRemove(target)
                    let observe = allowed && candidate.kind == .empty && !removedHere && !removedBelow && (before ?? 0) > 0 && Run.isDirectory(target)
                    let done = allowed && run.safePaths.remove(target, shell: run.shell, stderr: .file(run.log.raw),
                                                               onPartial: observe ? { removedBelow = true } : nil)
                    let gone = run.safePaths.pathStatus(target) == ENOENT
                    if gone && !done { disappeared = true }
                    if done && gone { removedHere = true } else if allowed { stayed = true }
                }
                if removedHere || removedBelow {
                    let recovered = candidate.kind == .empty ? run.recoveredKB(path, since: before, missingIsZero: false) : before ?? 0
                    guard removedHere || recovered > 0 else { continue }
                    removed = true
                    // The root decrease also includes a listed child that vanished without a successful rm.
                    if disappeared { continue }
                    freed = Size.addingKB(freed, recovered) ?? freed
                }
            }
            if !removed, !listed, !refused, !stayed, let missing = paths.first(where: { !$0.isEmpty }) {
                run.log.append("\(missing): \(String(cString: strerror(ENOENT)))\n")
                stayed = true
            }
            if stayed && (candidate.kind != .empty || !removed) {
                recordRecovery()
                if removed { run.didClean = true }
                out.err("%s: could not remove all of it (see the report)", candidate.label)
                return (.failed, 0, nil)
            }
            if !removed, refused, !listed {
                out.err("%s: nothing removed, the path is outside what macup may delete (see the report)", candidate.label)
                return (.failed, 0, .outside)
            }
        case .cmd:
            let before = run.cleanupKB(candidate.measureDir)
            let stray = candidate.task == Strays.task
            let result = stray ? Strays.stop(run, candidate.paths, label: candidate.label) : runKey(run, candidate.paths)
            if result.status == 2 { return (.skipped, 0, .open) }   // in use or still needed; runKey said why
            if result.status == partly { kept = true }
            guard result.status == 0 || kept else {
                out.err("%s: failed (see the report)", candidate.label)
                return (.failed, 0, nil)
            }
            if stray {
                run.stopped += 1
                out.ok("%s: stopped", candidate.label)
                return (.cleaned, 0, nil)
            }
            freed = max(0, result.freed ?? run.recoveredKB(candidate.measureDir, since: before))
        }
        // the report after a --pick must not count chats that just went
        if candidate.perPathBusy { run.aiChats = nil }
        run.didClean = true
        let outcome: Outcome = kept || refused || stayed ? .partial : .cleaned, reason: Reason? = stayed ? .notAllowed : refused ? .outside : nil
        // the Trash still holds it: nothing is freed until it is emptied
        recordRecovery()
        if candidate.movesToTrash {
            out.ok("%s: moved %s to the Trash", candidate.label, Size.hum(freed))
        } else {
            if freed >= 1024 { out.ok("%s: freed %s", candidate.label, Size.hum(freed)) } else if !stayed && !refused { out.ok("%s: cleaned", candidate.label) }
        }
        if stayed { out.info("%s: some of it stays, macOS did not let macup remove it (see the report)", candidate.label) }
        else if refused { out.info("%s: some of it stays, macup never deletes it (see the report)", candidate.label) }
        return (outcome, freed, reason)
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

    static func moveToTrash(_ run: Run, _ path: String) -> String? {
        let trash = run.env.home + "/.Trash"
        guard run.safePaths.allows(path), !Run.isSymlink(trash) else {
            run.log.append("macup refused to move: \(path)\n")
            return nil
        }
        let target = freeTrashName(run, trashName(path))
        guard mkdir(trash, 0o700) == 0 || errno == EEXIST else {
            let error = errno
            run.log.append("mkdir: \(trash): \(String(cString: strerror(error)))\n")
            return nil
        }
        return move(run, path, to: target) ? target : nil
    }

    static func move(_ run: Run, _ path: String, to target: String) -> Bool {
        if run.safePaths.move(path, to: target) { return true }
        run.log.append("mv: rename \(path) to \(target): \(String(cString: strerror(errno)))\n")
        return false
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
