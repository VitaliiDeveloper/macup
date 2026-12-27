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

    private(set) var paths = [String]()
    private var directories = Set<Identity>()
    private var absoluteNames = Set<String>()
    private var names = [Identity: Set<String>]()
    private var caseInsensitive = Set<dev_t>()

    init(paths: [String]) throws {
        try add(paths)
    }

    mutating func add(_ paths: [String]) throws {
        self.paths.append(contentsOf: paths)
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
            var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            guard fcntl(descriptor, F_GETPATH, &buffer) == 0, let physical = String(validatingUTF8: buffer) else {
                throw Failure.invalidDirectory
            }
            absoluteNames.insert(key(physical, on: parentInfo.st_dev))
            names[Identity(parentInfo), default: []].insert(key(name, on: parentInfo.st_dev))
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
    func excludes(_ name: String, in parent: stat, prefix: String) -> Bool {
        guard !absoluteNames.isEmpty else { return false }
        return names[Identity(parent)]?.contains(key(name, on: parent.st_dev)) == true
            || absoluteNames.contains(key(prefix + name, on: parent.st_dev))
    }

    func excludes(_ path: String) -> Bool {
        exclusion(of: path) ?? true
    }

    // Access checks fail closed. Only a confirmed exclusion can explain a missing measurement.
    func exclusion(of path: String) -> Bool? {
        guard !directories.isEmpty else { return false }
        guard Self.valid(path) else { return nil }
        var parent = open("/", Self.flags)
        guard parent >= 0 else { return nil }
        defer { close(parent) }
        var info = stat()
        guard fstat(parent, &info) == 0 else { return nil }
        if excludes(info) { return true }
        let components = path.utf8.split(separator: UInt8(ascii: "/"))
        var prefix = "/"
        for component in components.dropLast() {
            if component.elementsEqual(".".utf8) { continue }
            let name = String(decoding: component, as: UTF8.self)
            if excludes(name, in: info, prefix: prefix) { return true }
            prefix += name + "/"
            let child = openat(parent, name, Self.flags)
            guard child >= 0 else { return nil }
            close(parent)
            parent = child
            guard fstat(parent, &info) == 0 else { return nil }
            if excludes(info) { return true }
        }
        guard let leaf = components.last else { return false }
        let name = String(decoding: leaf, as: UTF8.self)
        if excludes(name, in: info, prefix: prefix) { return true }
        guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
        return info.st_mode & S_IFMT == S_IFLNK || excludes(info)
    }
}
