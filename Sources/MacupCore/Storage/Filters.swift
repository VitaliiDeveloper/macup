import Darwin
import Foundation

private func directorySpelling(_ path: String) -> String {
    guard path.utf8.first == UInt8(ascii: "/") else { return path }
    let parts = path.utf8.split(separator: UInt8(ascii: "/")).filter { !$0.elementsEqual(".".utf8) }
    return "/" + parts.map { String(decoding: $0, as: UTF8.self) }.joined(separator: "/")
}

extension StorageWalker {
    func scan(scope: String, home: String, now: Int64 = Int64(time(nil))) -> StorageReport {
        let root = directorySpelling(scope)
        let downloads = downloadsPath(scope: root, home: home)
        let prefix = downloads + "/"
        let downloadDepth = root == home ? 2 : root == downloads ? 1 : 0
        let cutoff = now - 91 * 86_400
        var large = StorageGroup(group: "large_files", scope: scope)
        var old = StorageGroup(group: "old_downloads", scope: downloadDepth == 0 ? scope : downloads)
        var installers = StorageGroup(group: "installers", scope: scope)
        var archives = StorageGroup(group: "archives", scope: scope)
        var union = StorageGroup(group: "matched", scope: scope)
        var counted = [String: Set<ino_t>]()
        var oldFolder: StorageGroup?

        func visit(_ item: StorageItem, _ info: stat, _ depth: Int) {
            let directory = info.st_mode & S_IFMT == S_IFDIR
            func first(_ group: String) -> Bool {
                directory || info.st_nlink <= 1 || counted[group, default: []].insert(info.st_ino).inserted
            }
            var matched = false
            if depth <= downloadDepth {
                oldFolder = nil
                if depth == downloadDepth, item.modified <= cutoff, Bash.starts(item.path, prefix) {
                    if directory { oldFolder = StorageGroup(group: old.group, scope: item.path) }
                    else {
                        if first(old.group) { old.include(item, limit: 100) }
                        matched = true
                    }
                }
            }
            if oldFolder != nil {
                if first(old.group) { oldFolder?.include(item, limit: 0) }
                matched = true
            }
            if !directory {
                if item.logicalBytes > 1_073_741_824 {
                    if first(large.group) { large.include(item, limit: 100) }
                    matched = true
                }
                switch (item.path as NSString).pathExtension.lowercased() {
                case "dmg", "pkg":
                    if first(installers.group) { installers.include(item, limit: 100) }
                    matched = true
                case "zip", "7z", "rar", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "zst", "tzst":
                    if first(archives.group) { archives.include(item, limit: 100) }
                    matched = true
                default: break
                }
            }
            if matched, first(union.group) { union.include(item, limit: 0) }
        }

        var walker = self
        walker.beforeContents = visit
        var report = walker.scan(scope: scope) { item, info, depth in
            if info.st_mode & S_IFMT == S_IFREG {
                if info.st_nlink <= 1 { visit(item, info, depth) }
            } else if depth == downloadDepth, let folder = oldFolder {
                if folder.incomplete { old.incomplete = true }
                let total = StorageItem(path: item.path, logicalBytes: folder.logicalBytes, allocatedBytes: folder.allocatedBytes,
                                        modified: item.modified)
                old.include(total, limit: 100)
                oldFolder = nil
            }
        }
        for var group in [large, old, installers, archives] {
            if report.incomplete { group.incomplete = true }
            report.groups.append(group)
        }
        report.incomplete = union.incomplete || report.groups.contains(where: \.incomplete)
        report.matchedLogicalBytes = union.logicalBytes
        report.matchedAllocatedBytes = union.allocatedBytes
        return report
    }

    private func downloadsPath(scope: String, home: String) -> String {
        let path = home + "/Downloads"
        guard scope == home || (Measure.parent(scope) == home && SafePaths.lastName(scope).lowercased() == "downloads"),
              !exclusions.excludes(path) else { return path }
        let descriptor = open(path, O_SEARCH | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard descriptor >= 0 else { return path }
        defer { close(descriptor) }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(descriptor, F_GETPATH, &buffer) == 0 else { return path }
        return String(validatingUTF8: buffer) ?? path
    }
}

extension ReviewedTrash {
    func reviewFiles(scope: String, paths: [String], exclusions: ScanExclusions) throws -> [Selection] {
        guard Directory.valid(scope), !paths.isEmpty else { throw Failure.invalidPath }
        let prefix = scope == "/" ? "/" : scope + "/"
        var seen = Set<Data>()
        for path in paths {
            Interrupt.check()
            guard Directory.valid(path), seen.insert(Data(path.utf8)).inserted else { throw Failure.invalidPath }
            guard path != "/", Bash.starts(path, prefix) else { throw Failure.outsideScope }
            guard !exclusions.excludes(path) else { throw Failure.excluded }
        }
        var seenExclusions = Set<Data>()
        let excluded = exclusions.paths.map(directorySpelling).filter { seenExclusions.insert(Data($0.utf8)).inserted }
        var identities = Set<Identity>()
        return try paths.map { path in
            Interrupt.check()
            let selection = try review(scope: scope, path: path, exclusions: excluded)
            guard identities.insert(selection.identity).inserted else { throw Failure.invalidPath }
            return selection
        }
    }
}
