import Darwin
import Foundation
import UniformTypeIdentifiers

struct StorageWalker {
    enum Status: String {
        case complete, missing, excluded, incomplete, unavailable

        var incomplete: Bool { self == .incomplete || self == .unavailable }
    }

    enum Descent { case descend, skip, measure }

    struct Inventory {
        let homeDepth: Int
        let owner: uid_t
        let countHardLink: (stat) -> Bool
        let includePackage: (String) -> Bool
    }

    let exclusions: ScanExclusions
    var expectedRoot: ReviewedTrash.Stamp?
    var seconds: Int = 0
    var inventory: Inventory?
    // Filters need directory ages before descent and every linked name before deduplication.
    var beforeContents: ((StorageItem, stat, Int) -> Void)?

    func scan(scope: String, visit: (StorageItem, stat, Int) -> Void = { _, _, _ in }) -> StorageReport {
        var report = StorageReport(scope: scope)
        var children = StorageGroup(group: "children", scope: scope)
        let status = walk(scope: scope, skipped: { report.skipped.insert($0) }) { item, info, depth in
            if depth == 1 { children.include(item, limit: 100) }
            visit(item, info, depth)
        }
        if status.incomplete { children.incomplete = true }
        report.rootUnavailable = status == .unavailable
        report.incomplete = children.incomplete
        report.groups = [children]
        return report
    }

    func walk(scope: String, skipped: (StorageReport.Skip) -> Void = { _ in },
              directory: (String, Int) -> Descent = { _, _ in .descend },
              visit: (StorageItem, stat, Int) -> Void) -> Status {
        walk(scope: scope, deep: false, skipped: skipped, directory: directory) { item, info, depth, _ in
            visit(item, info, depth)
        }
    }

    struct LinkedFile {
        let device: dev_t
        let inode: ino_t
        let logicalBytes: Int64
        let allocatedBytes: Int64
    }

    // Deep groups deduplicate the links passed to visit separately from directory totals.
    func walk(scope: String, deep: Bool, skipped: (StorageReport.Skip) -> Void,
              failed: (String) -> Void = { _ in }, directory: (String, Int) -> Descent,
              visit: (StorageItem, stat, Int, ArraySlice<LinkedFile>) -> Void) -> Status {
        let start = DispatchTime.now().uptimeNanoseconds
        var status = Status.complete
        var hardLinks = Set<ino_t>()
        var links = [LinkedFile]()

        @discardableResult
        func fail(_ path: String, openingRoot: Bool = false) -> Status {
            status = openingRoot && !deep ? .unavailable : .incomplete
            failed(path)
            return status
        }

        func unavailable() -> Status { fail(scope, openingRoot: true) }

        func stopped() -> Bool {
            Interrupt.check()
            guard seconds > 0, (DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000 >= UInt64(seconds) else { return false }
            fail(scope)
            return true
        }

        func bound(_ descriptor: Int32, to path: String) -> Bool {
            guard Self.matches(descriptor, path) else {
                fail(path)
                return false
            }
            return true
        }

        let components = scope.utf8.split(separator: UInt8(ascii: "/"))
        guard !stopped() else { return status }
        guard scope.utf8.first == UInt8(ascii: "/"), !scope.utf8.contains(0),
              !components.contains(where: { $0.elementsEqual("..".utf8) || $0.elementsEqual(".".utf8) }) else { return unavailable() }
        var root = open("/", Self.flags | O_SEARCH)
        guard root >= 0 else { return unavailable() }
        defer { close(root) }
        var rootInfo = stat()
        guard fstat(root, &rootInfo) == 0 else { return unavailable() }
        if exclusions.excludes(rootInfo) { return .excluded }
        var path = "/"
        var homeDevice: dev_t?
        for (index, component) in components.enumerated() {
            let name = String(decoding: component, as: UTF8.self)
            guard !stopped() else { return status }
            guard Self.matches(root, path) else { return fail(scope) }
            if exclusions.excludes(name, in: rootInfo, prefix: path == "/" ? path : path + "/") { return .excluded }
            let parentDevice = rootInfo.st_dev
            guard fstatat(root, name, &rootInfo, AT_SYMLINK_NOFOLLOW) == 0 else {
                if homeDevice != nil, errno == ENOENT, Self.matches(root, path) { return .missing }
                return unavailable()
            }
            if exclusions.excludes(rootInfo) { return .excluded }
            if let inventory {
                if let homeDevice, rootInfo.st_dev != homeDevice {
                    skipped(.otherVolumes)
                    return unavailable()
                }
                if rootInfo.st_mode & S_IFMT == S_IFLNK { skipped(.symbolicLinks) }
                if index + 1 >= inventory.homeDepth, rootInfo.st_uid != inventory.owner {
                    skipped(.foreignOwners)
                    return unavailable()
                }
            }
            guard rootInfo.st_mode & S_IFMT == S_IFDIR else { return unavailable() }
            path = path == "/" ? path + name : path + "/" + name
            guard Self.available(name, rootInfo) else {
                skipped(.cloudItems)
                return unavailable()
            }
            guard let child = opened(root, name, path, rootInfo, O_SEARCH) else { return unavailable() }
            close(root)
            root = child
            let atHome = index + 1 == inventory?.homeDepth
            if inventory != nil, atHome || rootInfo.st_dev != parentDevice {
                var volume = statfs()
                guard fstatfs(root, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0 else {
                    skipped(.otherVolumes)
                    return unavailable()
                }
            }
            if atHome { homeDevice = rootInfo.st_dev }
            guard let package = Self.package(name, root) else { return unavailable() }
            if package && inventory?.includePackage(path) != true {
                skipped(.packages)
                return unavailable()
            }
        }
        if let expectedRoot, ReviewedTrash.Stamp(rootInfo) != expectedRoot { return fail(scope) }
        var volume = statfs()
        guard fstatfs(root, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0 else { return unavailable() }
        var rootAction = Descent.descend
        if deep {
            guard bound(root, to: path) else { return status }
            rootAction = directory(path, 0)
            guard bound(root, to: path), rootAction != .skip else { return status }
        }

        func decision(_ parent: Int32, _ name: String, _ path: String, _ info: stat, _ depth: Int, _ report: Bool) -> Descent {
            guard let child = opened(parent, name, path, info, O_SEARCH) else {
                fail(path)
                return .skip
            }
            defer { close(child) }
            guard let package = Self.package(name, child) else {
                fail(path)
                return .skip
            }
            guard bound(child, to: path) else { return .skip }
            if package && inventory?.includePackage(path) != true {
                if deep { return .measure }
                skipped(.packages)
                return .skip
            }
            let action = report ? directory(path, depth) : .measure
            return bound(child, to: path) ? action : .skip
        }

        func measure(_ parent: Int32, _ name: String, _ path: String, _ expected: stat, _ depth: Int, _ report: Bool) -> StorageItem? {
            guard !stopped() else { return nil }
            guard expected.st_blocks >= 0, expected.st_blocks <= Int64.max / 512,
                  let descriptor = opened(parent, name, path, expected, O_RDONLY) else {
                fail(path, openingRoot: depth == 0)
                return nil
            }
            guard let stream = fdopendir(descriptor) else {
                close(descriptor)
                fail(path, openingRoot: depth == 0)
                return nil
            }
            defer { closedir(stream) }
            var logical: Int64 = 0, allocated = expected.st_blocks * 512
            if report, depth > 0, let beforeContents {
                guard bound(descriptor, to: path) else { return nil }
                let folder = StorageItem(path: path, logicalBytes: 0, allocatedBytes: allocated, modified: Int64(expected.st_mtimespec.tv_sec))
                beforeContents(folder, expected, depth)
            }
            let prefix = path == "/" ? path : path + "/"
            while true {
                guard !stopped(), bound(descriptor, to: path) else { return nil }
                errno = 0
                guard let entry = readdir(stream) else {
                    if errno != 0 { fail(path) }
                    break
                }
                let start = UnsafeRawPointer(entry) + MemoryLayout<dirent>.offset(of: \dirent.d_name)!
                guard let name = String(validatingUTF8: start.assumingMemoryBound(to: CChar.self)) else {
                    fail(path)
                    continue
                }
                if name == "." || name == ".." || exclusions.excludes(name, in: expected, prefix: prefix) { continue }
                var info = stat()
                guard fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                    fail(prefix + name)
                    continue
                }
                guard info.st_dev == rootInfo.st_dev else {
                    if inventory != nil { skipped(.otherVolumes) }
                    continue
                }
                guard Self.available(name, info) else {
                    skipped(.cloudItems)
                    continue
                }
                guard info.st_ino == entry.pointee.d_ino else {
                    fail(prefix + name)
                    continue
                }
                if let inventory, info.st_uid != inventory.owner {
                    skipped(.foreignOwners)
                    continue
                }
                let child = prefix + name
                let item: StorageItem
                let firstLink = links.count
                switch info.st_mode & S_IFMT {
                case S_IFREG:
                    if info.st_size >= 0, info.st_blocks >= 0, info.st_blocks <= Int64.max / 512 {
                        if report, info.st_nlink > 1, let beforeContents {
                            guard bound(descriptor, to: path) else { return nil }
                            let link = StorageItem(path: child, logicalBytes: info.st_size, allocatedBytes: info.st_blocks * 512,
                                                   modified: Int64(info.st_mtimespec.tv_sec))
                            beforeContents(link, info, depth + 1)
                        }
                    } else {
                        fail(child)
                        continue
                    }
                    if info.st_nlink > 1 {
                        if deep {
                            links.append(LinkedFile(device: info.st_dev, inode: info.st_ino, logicalBytes: info.st_size, allocatedBytes: info.st_blocks * 512))
                        } else if let inventory {
                            guard inventory.countHardLink(info) else { continue }
                        } else if !hardLinks.insert(info.st_ino).inserted { continue }
                    }
                    item = StorageItem(path: child, logicalBytes: info.st_size, allocatedBytes: info.st_blocks * 512,
                                       modified: Int64(info.st_mtimespec.tv_sec))
                case S_IFDIR:
                    if exclusions.excludes(info) { continue }
                    let action = decision(descriptor, name, child, info, depth + 1, report)
                    guard bound(descriptor, to: path) else { return nil }
                    guard action != .skip, let result = measure(descriptor, name, child, info, depth + 1, action == .descend) else {
                        links.removeSubrange(firstLink...)
                        continue
                    }
                    item = result
                case S_IFLNK:
                    if inventory != nil { skipped(.symbolicLinks) }
                    continue
                default: continue
                }
                guard bound(descriptor, to: path) else { return nil }
                if report { visit(item, info, depth + 1, links[firstLink...]) }
                if depth == 0, report, !links.isEmpty { links.removeAll(keepingCapacity: true) }
                if deep, info.st_mode & S_IFMT == S_IFREG, info.st_nlink > 1 { continue }
                guard logical <= Int64.max - item.logicalBytes, allocated <= Int64.max - item.allocatedBytes else {
                    fail(path)
                    continue
                }
                logical += item.logicalBytes
                allocated += item.allocatedBytes
            }
            // An unlinked descriptor can still return its old path from F_GETPATH.
            guard let current = opened(AT_FDCWD, path, path, expected, O_SEARCH) else {
                fail(path)
                return nil
            }
            close(current)
            var after = stat()
            if fstat(descriptor, &after) != 0 || after.st_mtimespec.tv_sec != expected.st_mtimespec.tv_sec
                || after.st_mtimespec.tv_nsec != expected.st_mtimespec.tv_nsec {
                fail(path)
            }
            return StorageItem(path: path, logicalBytes: logical, allocatedBytes: allocated, modified: Int64(expected.st_mtimespec.tv_sec))
        }

        let total = measure(root, ".", path, rootInfo, 0, rootAction == .descend)
        if rootAction == .measure, let total { visit(total, rootInfo, 0, links[...]) }
        if inventory != nil, rootAction == .descend, let total { visit(total, rootInfo, 0, []) }
        return status
    }

    private static let flags = O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC

    static func matches(_ descriptor: Int32, _ path: String) -> Bool {
        withUnsafeTemporaryAllocation(of: CChar.self, capacity: Int(MAXPATHLEN)) { buffer in
            fcntl(descriptor, F_GETPATH, buffer.baseAddress!) == 0 && strcmp(buffer.baseAddress!, path) == 0
        }
    }

    private func opened(_ parent: Int32, _ name: String, _ path: String, _ expected: stat, _ mode: Int32) -> Int32? {
        let descriptor = openat(parent, name, Self.flags | mode)
        guard descriptor >= 0 else { return nil }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_ino == expected.st_ino,
              inventory == nil || info.st_uid == expected.st_uid,
              !exclusions.excludes(info), Self.available(name, info, on: expected.st_dev),
              Self.matches(descriptor, path) else {
            close(descriptor)
            return nil
        }
        return descriptor
    }

    static func available(_ name: String, _ info: stat, on device: dev_t? = nil) -> Bool {
        if let device, info.st_dev != device { return false }
        return info.st_flags & UInt32(SF_DATALESS) == 0 && !name.hasSuffix(".icloud")
    }

    static func package(_ name: String, _ descriptor: Int32) -> Bool? {
        let suffix = (name as NSString).pathExtension
        if !suffix.isEmpty, UTType(filenameExtension: suffix, conformingTo: .directory)?.conforms(to: .package) == true { return true }
        var finder = [UInt8](repeating: 0, count: 32)
        let size = fgetxattr(descriptor, "com.apple.FinderInfo", &finder, finder.count, 0, 0)
        if size < 0 { return errno == ENOATTR || errno == ENOTSUP ? false : nil }
        // Finder's kHasBundle flag is bit 13 of the big-endian flags at offset 8.
        return size == finder.count ? finder[8] & 0x20 != 0 : nil
    }
}

extension StorageGroup {
    mutating func include(_ item: StorageItem, limit: Int) {
        guard logicalBytes <= Int64.max - item.logicalBytes, allocatedBytes <= Int64.max - item.allocatedBytes else {
            incomplete = true
            return
        }
        logicalBytes += item.logicalBytes
        allocatedBytes += item.allocatedBytes
        func precedes(_ other: StorageItem) -> Bool {
            if item.allocatedBytes != other.allocatedBytes { return item.allocatedBytes > other.allocatedBytes }
            return item.path.utf8.lexicographicallyPrecedes(other.path.utf8)
        }
        if items.count >= limit {
            truncated = true
            guard let last = items.last, precedes(last) else { return }
            items.removeLast()
        }
        items.insert(item, at: items.firstIndex(where: precedes) ?? items.endIndex)
    }
}
