import CryptoKit
import Darwin
import Foundation

/// A reviewed app can contain directories. Every descendant must be safe to move with it.
struct AppFiles {
    typealias Directory = ReviewedTrash.Directory
    typealias Stamp = ReviewedTrash.Stamp
    typealias Failure = ReviewedTrash.Failure

    let device: dev_t

    func directory(_ path: String) throws -> Directory {
        guard path.utf8.count < MAXPATHLEN else { throw Failure.unsupported }
        errno = 0
        let folder = try Directory(path)
        guard folder.info.st_dev == device, folder.chain.dropFirst().allSatisfy({ $0.device == device }) else { throw Failure.unsupported }
        return folder
    }

    func optionalNames(_ path: String) throws -> [String] {
        let folder: Directory
        do { folder = try directory(path) }
        catch Failure.unavailable where errno == ENOENT { return [] }
        return try names(folder)
    }

    func names(_ folder: Directory) throws -> [String] {
        let file = openat(folder.descriptor, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard file >= 0 else { throw Failure.unavailable }
        var names = [String]()
        try entries(file) { name, _ in names.append(name) }
        return names.sorted(by: Names.codePointOrder)
    }

    private func entries(_ file: Int32, visit: (String, UInt8) throws -> Void) throws {
        guard let handle = fdopendir(file) else { close(file); throw Failure.unavailable }
        defer { closedir(handle) }
        while true {
            Interrupt.check()
            errno = 0
            guard let entry = readdir(handle) else {
                guard errno == 0 else { throw Failure.unavailable }
                return
            }
            let start = UnsafeRawPointer(entry) + MemoryLayout<dirent>.offset(of: \dirent.d_name)!
            let bytes = UnsafeRawBufferPointer(start: start, count: Int(entry.pointee.d_namlen))
            guard let name = String(bytes: bytes, encoding: .utf8) else { throw Failure.unsupported }
            if name != ".", name != ".." { try visit(name, entry.pointee.d_type) }
        }
    }

    // Leftovers.bundledIDs also checks helpers and extensions beyond the display depth.
    func otherClientIDs(in roots: [String], listed: Set<String>, processes: Set<String>) throws -> Set<String> {
        func isClient(_ name: String) -> Bool {
            name.hasSuffix(".app") || name.hasSuffix(".appex") || name.hasSuffix(".xpc")
        }
        var pending = roots
        var unidentified = Set<String>(), identifiers = Set<String>()
        while let path = pending.popLast() {
            let file = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
            guard file >= 0 else { throw Failure.unavailable }
            var info = stat()
            guard fstat(file, &info) == 0, info.st_dev == device, info.st_flags & UInt32(SF_DATALESS) == 0 else {
                close(file)
                throw Failure.unavailable
            }
            let folder = Leftovers.basename(path).lowercased()
            let client = isClient(folder)
            if client { unidentified.insert(path) }
            try entries(file) { name, type in
                var directory = type == DT_DIR, link = type == DT_LNK
                if type == DT_UNKNOWN {
                    var child = stat()
                    guard fstatat(file, name, &child, AT_SYMLINK_NOFOLLOW) == 0 else { throw Failure.unavailable }
                    directory = child.st_mode & S_IFMT == S_IFDIR
                    link = child.st_mode & S_IFMT == S_IFLNK
                }
                if link {
                    let child = path + "/" + name
                    guard !processes.contains(child.lowercased()) else { throw Failure.unsupported }
                    guard path.split(separator: "/").contains(where: { isClient($0.lowercased()) }) else { throw Failure.unsupported }
                    let clientFolders = ["contents", "library", "loginitems", "plugins", "xpcservices", "helpers", "extensions"]
                    if isClient(name.lowercased()) || clientFolders.contains(name.lowercased()) || clientFolders.contains(folder) {
                        guard folder.hasSuffix(".framework") else { throw Failure.unsupported }
                        try verifyFrameworkLink(name, in: path, descriptor: file)
                    }
                }
                if directory { pending.append(path + "/" + name) }
                if (client || folder == "contents") && name.lowercased() == "info.plist" {
                    let owner = client ? path : Measure.parent(path)
                    unidentified.remove(owner)
                    if !client && listed.contains(owner) { return }
                    let metadata = try plist(path + "/" + name)
                    guard let identifier = metadata["CFBundleIdentifier"] as? String, identifier.utf8.count <= NAME_MAX, Leftovers.isLabel(identifier)
                    else { throw Failure.unsupported }
                    identifiers.insert(identifier)
                }
            }
        }
        guard unidentified.isEmpty else { throw Failure.unavailable }
        return identifiers
    }

    // The physical walk sees the client exactly once under Versions. Never follow the alias.
    private func verifyFrameworkLink(_ name: String, in framework: String, descriptor: Int32) throws {
        func target(_ file: Int32, _ entry: String) throws -> String {
            var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            let count = readlinkat(file, entry, &buffer, buffer.count)
            guard count > 0, count < buffer.count, let path = String(validatingUTF8: buffer) else { throw Failure.unsupported }
            return path
        }
        let parts = try target(descriptor, name).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "Versions", Leftovers.same(String(parts[2]), name) else { throw Failure.unsupported }
        var version = String(parts[1])
        if version == "Current" {
            let versions = try directory(framework + "/Versions")
            version = try target(versions.descriptor, "Current")
        }
        guard !version.utf8.contains(UInt8(ascii: "/")) else { throw Failure.unsupported }
        _ = try directory(framework + "/Versions/" + version + "/" + name)
    }

    func stamp(_ parent: Directory, _ name: String) throws -> Stamp {
        guard let entry = parent.stamp(name), entry.identity.device == device,
              entry.flags & UInt32(SF_DATALESS) == 0 else { throw Failure.unavailable }
        return entry
    }

    private func read(_ parent: Directory, _ name: String, _ expected: Stamp, visit: (Data) -> Void) throws {
        guard expected.mode & S_IFMT == S_IFREG, expected.links == 1 else { throw Failure.unsupported }
        let file = openat(parent.descriptor, name, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { throw Failure.unavailable }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, Stamp(info) == expected else { throw Failure.changed }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: false)
        var remaining = expected.size
        while remaining > 0 {
            Interrupt.check()
            guard let bytes = try handle.read(upToCount: Int(min(remaining, 1_048_576))), !bytes.isEmpty else { throw Failure.unavailable }
            remaining -= off_t(bytes.count)
            visit(bytes)
        }
        guard fstat(file, &info) == 0, Stamp(info) == expected else { throw Failure.changed }
    }

    func plist(_ path: String) throws -> [String: Any] {
        let parent = try directory(Measure.parent(path)), name = Leftovers.basename(path)
        let entry = try stamp(parent, name)
        guard entry.size <= 4_194_304 else { throw Failure.unsupported }
        var bytes = Data()
        try read(parent, name, entry) { bytes.append($0) }
        guard let info = try PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any] else { throw Failure.unsupported }
        return info
    }

    static func protected(_ entry: Stamp) -> Bool {
        entry.owner != getuid() || entry.flags & UInt32(SF_RESTRICTED | SF_IMMUTABLE | UF_IMMUTABLE | SF_APPEND | UF_APPEND) != 0
    }

    func evidence(_ path: String, moving: Bool, bundle: Bool) throws -> String {
        var digest = SHA256()
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        func inspect(_ parent: Directory, _ name: String, _ relative: String) throws {
            let entry = try stamp(parent, name)
            guard !Self.protected(entry) else { throw Failure.unsupported }
            var bound = entry
            if moving && relative.isEmpty {
                // Both exclusive renames change the selected root's ctime. ReviewedTrash watches that vnode.
                bound.changed = 0
                bound.changedNanos = 0
            }
            digest.update(data: Data((relative + "\0").utf8))
            digest.update(data: try encoder.encode(bound))
            if entry.mode & S_IFMT == S_IFDIR {
                let folder = try directory(path + relative)
                guard Stamp(folder.info) == entry else { throw Failure.changed }
                for child in try names(folder) {
                    if child.lowercased().hasSuffix(".app") || (bundle && child.lowercased().contains("uninstall")) { throw Failure.unsupported }
                    try inspect(folder, child, relative + "/" + child)
                }
            } else {
                try read(parent, name, entry) { digest.update(data: $0) }
            }
            guard parent.stamp(name) == entry else { throw Failure.changed }
        }
        try inspect(directory(Measure.parent(path)), Leftovers.basename(path), "")
        return Data(digest.finalize()).base64EncodedString()
    }
}
