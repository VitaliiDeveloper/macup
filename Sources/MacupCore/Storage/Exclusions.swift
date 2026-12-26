import Darwin
import Foundation

struct ScanExclusions {
    enum Failure: Error { case invalidDirectory }

    private struct Identity: Hashable {
        let device: dev_t
        let inode: ino_t

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
        }
    }

    let paths: [String]
    private var directories = Set<Identity>()
    private var names = [Identity: Set<String>]()
    private var caseInsensitive = Set<dev_t>()

    init(paths: [String]) throws {
        self.paths = paths
        for path in paths {
            guard Self.valid(path) else { throw Failure.invalidDirectory }
            let components = path.utf8.split(separator: UInt8(ascii: "/"))
            let leaf = components.last(where: { !$0.elementsEqual(".".utf8) })
            let prefix = path.utf8[..<(leaf?.startIndex ?? path.utf8.endIndex)]
            let parent = open(String(decoding: prefix, as: UTF8.self), Self.flags)
            guard parent >= 0 else { throw Failure.invalidDirectory }
            defer { close(parent) }
            var parentInfo = stat()
            guard fstat(parent, &parentInfo) == 0 else { throw Failure.invalidDirectory }
            guard let leaf else {
                directories.insert(Identity(parentInfo))
                continue
            }
            let name = String(decoding: leaf, as: UTF8.self)
            let descriptor = openat(parent, name, Self.flags)
            guard descriptor >= 0 else { throw Failure.invalidDirectory }
            defer { close(descriptor) }
            var info = stat()
            guard fstat(descriptor, &info) == 0 else { throw Failure.invalidDirectory }
            directories.insert(Identity(info))
            if fpathconf(parent, _PC_CASE_SENSITIVE) != 1 { caseInsensitive.insert(parentInfo.st_dev) }
            let key = key(name, on: parentInfo.st_dev)
            names[Identity(parentInfo), default: []].insert(key)
        }
    }

    private static func valid(_ path: String) -> Bool {
        path.utf8.first == UInt8(ascii: "/") && !path.utf8.contains(0)
            && !path.utf8.split(separator: UInt8(ascii: "/")).contains { $0.elementsEqual("..".utf8) }
    }

    private static let flags = O_SEARCH | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY

    // Check the opened directory again before enumeration to catch a rename after lookup.
    func excludes(_ info: stat) -> Bool {
        directories.contains(Identity(info))
    }

    private func key(_ name: String, on device: dev_t) -> String {
        caseInsensitive.contains(device) ? name.folding(options: .caseInsensitive, locale: nil) : name
    }

    // Keep the original directory excluded after a rename, and protect its old name from replacements.
    func excludes(_ name: String, in parent: stat) -> Bool {
        guard let entries = names[Identity(parent)] else { return false }
        return entries.contains(key(name, on: parent.st_dev))
    }

    func excludes(_ path: String) -> Bool {
        guard !directories.isEmpty else { return false }
        guard Self.valid(path) else { return true }
        var parent = open("/", Self.flags)
        guard parent >= 0 else { return true }
        defer { close(parent) }
        var info = stat()
        guard fstat(parent, &info) == 0, !excludes(info) else { return true }
        let components = path.utf8.split(separator: UInt8(ascii: "/"))
        for component in components.dropLast() {
            let name = String(decoding: component, as: UTF8.self)
            if excludes(name, in: info) { return true }
            let child = openat(parent, name, Self.flags)
            guard child >= 0 else { return true }
            close(parent)
            parent = child
            guard fstat(parent, &info) == 0, !excludes(info) else { return true }
        }
        guard let leaf = components.last else { return false }
        let name = String(decoding: leaf, as: UTF8.self)
        guard !excludes(name, in: info), fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return true }
        return info.st_mode & S_IFMT == S_IFLNK || excludes(info)
    }
}
