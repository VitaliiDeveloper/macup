import Darwin
import Foundation

/// How a picked leftover leaves: into the Trash, never deleted, and only paths the scan found. Each is judged again right
/// before it moves: an app may have come back, or the program may be running.
extension Leftovers {
    /// `to_trash`: the actual destination, or nil if refused or unsuccessful (the report says why).
    static func toTrash(_ run: Run, _ path: String, sudo: Bool = false) -> String? {
        let home = run.env.home
        if path.isEmpty || Bash.holds(path, "/../") || Bash.ends(path, "/..") || Bash.holds(path, "/./") || Bash.ends(path, "/.") {
            run.log.append("macup refused to move: \(path)\n")
            return nil
        }
        let status = run.safePaths.pathStatus(path)
        if status == ELOOP || Run.isSymlink(home + "/.Trash") {
            run.log.append("macup refused a symlink: \(path)\n")
            return nil
        }
        if status == ENOENT {
            run.log.append("mv: \(path): \(String(cString: strerror(status)))\n")
            return nil
        }
        guard status == 0, Bash.lines(state(run).allow).contains(where: { same($0, path) }) else {
            run.log.append("macup refused to move: \(path)\n")
            return nil
        }
        guard run.shell.tl(0, ["mkdir", "-p", home + "/.Trash"], stderr: .file(run.log.raw)) == 0 else { return nil }
        let target = Cleanup.freeTrashName(run, Cleanup.trashName(path))
        if sudo {
            let trash = run.safePaths.openDirectory(home + "/.Trash")
            guard trash >= 0 else { return nil }
            defer { close(trash) }
            let name = "./" + basename(target)
            func sudoInTrash(_ arguments: [String]) -> Bool {
                guard let process = run.shell.spawn(["sudo"] + arguments, stderr: .file(run.log.raw), directory: trash) else { return false }
                return Shell.wait(process) == 0
            }
            var source = stat(), trashInfo = stat(), moved = stat()
            guard lstat(path, &source) == 0, source.st_mode & S_IFMT != S_IFLNK,
                  fstat(trash, &trashInfo) == 0 else { return nil }
            // Across volumes mv would remove the source before the identity check can reject the copy.
            guard source.st_dev == trashInfo.st_dev else {
                run.log.append("mv: \(path) to \(target): \(String(cString: strerror(EXDEV)))\n")
                return nil
            }
            guard fstatat(trash, name, &moved, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT,
                  sudoInTrash(["mv", "-n", path, name]),
                  fstatat(trash, name, &moved, AT_SYMLINK_NOFOLLOW) == 0,
                  moved.st_dev == source.st_dev, moved.st_ino == source.st_ino else { return nil }
            guard sudoInTrash(["chown", "-R", "-P", "-h", String(getuid()), name]) else { return nil }
        } else if !Cleanup.move(run, path, to: target) {
            // macOS keeps a container folder itself; what is inside can go
            guard Bash.starts(path, home + "/Library/Containers/") || Bash.starts(path, home + "/Library/Group Containers/"), Run.isDirectory(path) else { return nil }
            guard let entries = try? FileManager.default.contentsOfDirectory(atPath: path), !entries.isEmpty, mkdir(target, 0o700) == 0 else { return nil }
            for entry in entries {
                if !Cleanup.move(run, path + "/" + entry, to: target + "/" + entry) { return nil }
            }
            return isEmptyFolder(path) ? target : nil
        }
        state(run).trashMoves.append((path, target))
        return target
    }

    /// A folder macup cannot read counts as not empty: 2.9 took it for empty, so a root-only vendor folder went to the Trash
    /// with other products' data in it.
    static func isEmptyFolder(_ path: String) -> Bool {
        (try? FileManager.default.contentsOfDirectory(atPath: path))?.isEmpty ?? false
    }

    /// `re_esc`: a path as a pgrep pattern that matches only itself.
    static func literalPattern(_ text: String) -> String {
        text.unicodeScalars.map { "[]\\.*^$+?(){}|/".unicodeScalars.contains($0) ? "\\\($0)" : String($0) }.joined()
    }

    /// `orph_still`.
    static func stillOrphaned(_ run: Run, _ orphan: Orphan) -> Bool {
        guard run.safePaths.pathStatus(orphan.plist) == 0 else { return false }
        if !orphan.program.isEmpty, Cleanup.running(run, literalPattern(orphan.program)) { return false }
        let state = state(run)
        switch orphan.reason {
        case .empty: return (plist(orphan.plist) as? [String: Any])?.isEmpty == true
        case .missing: return access(orphan.program, F_OK) != 0
        case .gone:
            if !state.rescanned {
                scanApps(run, state)
                state.rescanned = true
            }
            if teamInstalled(run, state, teamOf(run, orphan.program)) { return false }
            return !(associatedIDs(plist(orphan.plist)) + [orphan.label]).contains { !$0.isEmpty && vendorInstalled(state, vendorOf($0)) }
        case .broken: return false
        }
    }

    /// `run_orph`: the agent stopped, then its file, helper and folder to the Trash; `freed` is the folder's size.
    static func removeAgent(_ run: Run, _ index: Int) -> Cleanup.KeyResult {
        let state = state(run)
        // orph_still finds no file for an index the scan does not have, and names the item as bash names an empty one
        guard state.orphans.indices.contains(index) else {
            run.out.info("%s: still in use, skipped", " · " + run.out.i18n.translate("background program"))
            return (2, nil)
        }
        let orphan = state.orphans[index]
        guard stillOrphaned(run, orphan) else {
            run.out.info("%s: still in use, skipped", "\(orphan.name) · \(kind(run, orphan))")
            return (2, nil)
        }
        let target = "\(domain(orphan))/\(orphan.label)"
        if orphan.reason != .empty, isLabel(orphan.label),
           run.shell.tl(0, ["launchctl", "print", target], stdout: .null, stderr: .null) == 0 {
            _ = run.shell.tl(0, (orphan.system ? ["sudo"] : []) + ["launchctl", "bootout", target], stderr: .file(run.log.raw))
        }
        let folder = orphan.folder
        let size = run.cleanupKB(folder, missingIsZero: false)
        guard toTrash(run, orphan.plist, sudo: orphan.system) != nil else { return (1, nil) }
        let helperPath = helper(run, orphan)
        if !helperPath.isEmpty, toTrash(run, helperPath, sudo: orphan.system) == nil { return (1, nil) }
        guard !folder.isEmpty else { return (0, 0) }
        guard let destination = toTrash(run, folder, sudo: orphan.system) else { return (1, nil) }
        let parent = Measure.parent(folder)
        if Run.isDirectory(parent), isEmptyFolder(parent) { _ = toTrash(run, parent, sudo: orphan.system) }
        return (0, run.trashedKB(destination, upTo: size))
    }

    static func isLabel(_ line: String) -> Bool {
        !line.isEmpty && line.unicodeScalars.allSatisfy { ("A"..."Z").contains($0) || ("a"..."z").contains($0) || ("0"..."9").contains($0) || "._-".unicodeScalars.contains($0) }
    }

    /// `run_odata`: a vendor's data to the Trash, unless an app of the vendor is back or a file in it is open.
    static func removeData(_ run: Run, _ index: Int) -> Cleanup.KeyResult {
        let state = state(run)
        guard state.data.indices.contains(index) else { return (0, nil) }
        let data = state.data[index], label = "\(data.name) · \(run.out.i18n.translate("data of a deleted app"))"
        scanApps(run, state)
        if vendorInstalled(state, data.vendor) || Cleanup.openIn(run.shell, data.paths) {
            run.out.info("%s: still in use, skipped", label)
            return (2, nil)
        }
        var freed: Int64 = 0
        var moved = false, failed = false
        for path in Bash.lines(data.paths) where !path.isEmpty {
            let before = run.cleanupKB(path, missingIsZero: false)
            // An earlier pick can take the same folder. A missing child must also exist at that move's destination.
            let covered = before == nil && run.safePaths.pathStatus(path) == ENOENT && state.trashMoves.contains { move in
                Bash.starts(path + "/", move.source + "/") && run.safePaths.pathStatus(move.target + Cleaners.after(move.source, path)) == 0
            }
            if covered { moved = true; continue }
            guard let target = toTrash(run, path) else { failed = true; continue }
            moved = true
            let amount = run.trashedKB(target, upTo: run.recoveredKB(path, since: before))
            freed = Size.addingKB(freed, amount) ?? freed
        }
        guard moved else { return (1, nil) }
        guard failed else { return (0, freed) }
        run.out.warn("%s: some files could not be moved (see the report)", label)
        return (Cleanup.partly, freed)
    }

    /// `run_devc`: what is inside goes to ~/.Trash/<bundle id>, while it is still a dev container (or, for clean.app_containers,
    /// an app container), no app has its id and nothing in it is open.
    static func removeContainer(_ run: Run, _ container: String, dev: Bool = true) -> Cleanup.KeyResult {
        let name = basename(container)
        guard dev ? devContainer(run, container) : appContainer(run, container), run.safePaths.pathStatus(container) == 0,
              Run.isDirectory(container), !Run.isSymlink(run.env.home + "/.Trash") else {
            run.log.append("macup refused container: \(container)\n")
            return (1, nil)
        }
        guard let installed = dev ? appFor(run, name) : appInstalled(run, name) else {
            run.out.info("%s: macup cannot tell right now which apps are installed, skipped", name)
            return (2, nil)
        }
        if installed || Cleanup.openIn(run.shell, container) {
            run.out.info("%s: still in use, skipped", name)
            return (2, nil)
        }
        let entries = ["*", ".[!.]*", "..?*"].flatMap { Names.glob(container, $0) }.filter { basename($0) != containerMarker }
        let size = run.cleanupKB(container), target = Cleanup.freeTrashName(run, name)
        guard entries.contains(where: { run.safePaths.pathStatus($0) == 0 }) else {
            run.log.append("macup found nothing to move: \(container)\n")
            return (1, nil)
        }
        guard (mkdir(run.env.home + "/.Trash", 0o700) == 0 || errno == EEXIST), mkdir(target, 0o700) == 0 else { return (1, nil) }
        var moved = 0
        for entry in entries {
            if Cleanup.move(run, entry, to: target + "/" + basename(entry)) { moved += 1 }
        }
        guard moved > 0 else { return (1, nil) }
        let amount = run.trashedKB(target, upTo: run.recoveredKB(container, since: size, missingIsZero: false))
        guard moved < entries.count else { return (0, amount) }
        run.out.warn("%s: some files could not be moved (see the report)", name)
        return (Cleanup.partly, amount)
    }

    /// What macOS keeps in a container it made; an emptied container still has it.
    static let containerMarker = ".com.apple.containermanagerd.metadata.plist"
}
