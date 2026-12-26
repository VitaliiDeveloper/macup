import Darwin
import Foundation

struct StorageWalker {
    enum Status {
        case complete, excluded, incomplete

        var incomplete: Bool { self == .incomplete }
    }

    enum Descent { case descend, skip, measure }

    let exclusions: ScanExclusions
    var seconds: Int = 0

    func scan(scope: String, visit: (StorageItem, stat, Int) -> Void = { _, _, _ in }) -> StorageReport {
        var children = StorageGroup(group: "children", scope: scope)
        let status = walk(scope: scope) { item, info, depth in
            if depth == 1 { children.include(item, limit: 100) }
            visit(item, info, depth)
        }
        if status.incomplete { children.incomplete = true }
        return StorageReport(scope: scope, incomplete: children.incomplete, groups: [children])
    }

    func walk(scope: String, directory: (String, Int) -> Descent = { _, _ in .descend },
              visit: (StorageItem, stat, Int) -> Void) -> Status {
        let start = DispatchTime.now().uptimeNanoseconds
        var status = Status.complete
        var hardLinks = Set<ino_t>()

        func stopped() -> Bool {
            Interrupt.check()
            guard seconds > 0, (DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000 >= UInt64(seconds) else { return false }
            status = .incomplete
            return true
        }

        let components = scope.utf8.split(separator: UInt8(ascii: "/"))
        guard scope.utf8.first == UInt8(ascii: "/"), !scope.utf8.contains(0), !stopped(),
              !components.contains(where: { $0.elementsEqual("..".utf8) || $0.elementsEqual(".".utf8) }) else { return .incomplete }
        var root = open("/", Self.flags | O_SEARCH)
        guard root >= 0 else { return .incomplete }
        defer { close(root) }
        var rootInfo = stat()
        guard fstat(root, &rootInfo) == 0 else { return .incomplete }
        if exclusions.excludes(rootInfo) { return .excluded }
        var path = "/"
        for component in components {
            let name = String(decoding: component, as: UTF8.self)
            guard !stopped(), fstatat(root, name, &rootInfo, AT_SYMLINK_NOFOLLOW) == 0,
                  rootInfo.st_mode & S_IFMT == S_IFDIR else { return .incomplete }
            if exclusions.excludes(rootInfo) { return .excluded }
            path = path == "/" ? path + name : path + "/" + name
            guard Self.available(name, rootInfo), Self.package(path) == false,
                  let child = opened(root, name, path, rootInfo, O_SEARCH) else { return .incomplete }
            close(root)
            root = child
        }
        var volume = statfs()
        guard fstatfs(root, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0 else { return .incomplete }

        func measure(_ parent: Int32, _ name: String, _ path: String, _ expected: stat, _ depth: Int, _ report: Bool) -> StorageItem? {
            guard !stopped(), expected.st_blocks >= 0, expected.st_blocks <= Int64.max / 512,
                  let descriptor = opened(parent, name, path, expected, O_RDONLY) else {
                status = .incomplete
                return nil
            }
            guard let stream = fdopendir(descriptor) else {
                close(descriptor)
                status = .incomplete
                return nil
            }
            defer { closedir(stream) }
            var logical: Int64 = 0, allocated = expected.st_blocks * 512
            let prefix = path == "/" ? path : path + "/"
            while true {
                if stopped() { return nil }
                errno = 0
                guard let entry = readdir(stream) else {
                    if errno != 0 { status = .incomplete }
                    break
                }
                let start = UnsafeRawPointer(entry) + MemoryLayout<dirent>.offset(of: \dirent.d_name)!
                guard let name = String(validatingUTF8: start.assumingMemoryBound(to: CChar.self)) else {
                    status = .incomplete
                    continue
                }
                if name == "." || name == ".." { continue }
                var info = stat()
                guard fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                    status = .incomplete
                    continue
                }
                guard Self.available(name, info, on: rootInfo.st_dev) else { continue }
                guard info.st_ino == entry.pointee.d_ino else {
                    status = .incomplete
                    continue
                }
                let child = prefix + name
                let item: StorageItem
                switch info.st_mode & S_IFMT {
                case S_IFREG:
                    guard info.st_size >= 0, info.st_blocks >= 0, info.st_blocks <= Int64.max / 512 else {
                        status = .incomplete
                        continue
                    }
                    if info.st_nlink > 1, !hardLinks.insert(info.st_ino).inserted { continue }
                    item = StorageItem(path: child, logicalBytes: info.st_size, allocatedBytes: info.st_blocks * 512,
                                       modified: Int64(info.st_mtimespec.tv_sec))
                case S_IFDIR:
                    if exclusions.excludes(info) { continue }
                    guard let package = Self.package(child) else {
                        status = .incomplete
                        continue
                    }
                    if package { continue }
                    let action = report ? directory(child, depth + 1) : .measure
                    guard action != .skip, let result = measure(descriptor, name, child, info, depth + 1, action == .descend) else { continue }
                    item = result
                default: continue
                }
                if report { visit(item, info, depth + 1) }
                guard logical <= Int64.max - item.logicalBytes, allocated <= Int64.max - item.allocatedBytes else {
                    status = .incomplete
                    continue
                }
                logical += item.logicalBytes
                allocated += item.allocatedBytes
            }
            var after = stat()
            if fstat(descriptor, &after) != 0 || after.st_mtimespec.tv_sec != expected.st_mtimespec.tv_sec
                || after.st_mtimespec.tv_nsec != expected.st_mtimespec.tv_nsec {
                status = .incomplete
            }
            return StorageItem(path: path, logicalBytes: logical, allocatedBytes: allocated, modified: Int64(expected.st_mtimespec.tv_sec))
        }

        _ = measure(root, ".", path, rootInfo, 0, true)
        return status
    }

    private static let flags = O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC

    private func opened(_ parent: Int32, _ name: String, _ path: String, _ expected: stat, _ mode: Int32) -> Int32? {
        let descriptor = openat(parent, name, Self.flags | mode)
        guard descriptor >= 0 else { return nil }
        var info = stat()
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fstat(descriptor, &info) == 0, info.st_ino == expected.st_ino,
              !exclusions.excludes(info), Self.available(name, info, on: expected.st_dev),
              fcntl(descriptor, F_GETPATH, &buffer) == 0, let actual = String(validatingUTF8: buffer),
              actual.utf8.elementsEqual(path.utf8) else {
            close(descriptor)
            return nil
        }
        return descriptor
    }

    static func available(_ name: String, _ info: stat, on device: dev_t? = nil) -> Bool {
        if let device, info.st_dev != device { return false }
        return info.st_flags & UInt32(SF_DATALESS) == 0 && !name.hasSuffix(".icloud")
    }

    private static func package(_ path: String) -> Bool? {
        autoreleasepool {
            try? URL(fileURLWithPath: path, isDirectory: true).resourceValues(forKeys: [.isPackageKey]).isPackage
        }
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
