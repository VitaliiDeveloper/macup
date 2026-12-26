import Darwin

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

    init(paths: [String]) throws {
        self.paths = paths
        for path in paths {
            guard Self.valid(path) else { throw Failure.invalidDirectory }
            let descriptor = open(path, Self.flags)
            guard descriptor >= 0 else { throw Failure.invalidDirectory }
            defer { close(descriptor) }
            var info = stat()
            guard fstat(descriptor, &info) == 0 else { throw Failure.invalidDirectory }
            directories.insert(Identity(info))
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
            let child = openat(parent, String(decoding: component, as: UTF8.self), Self.flags)
            guard child >= 0 else { return true }
            close(parent)
            parent = child
            guard fstat(parent, &info) == 0, !excludes(info) else { return true }
        }
        guard let name = components.last else { return false }
        guard fstatat(parent, String(decoding: name, as: UTF8.self), &info, AT_SYMLINK_NOFOLLOW) == 0 else { return true }
        return info.st_mode & S_IFMT == S_IFLNK || excludes(info)
    }
}
