import CryptoKit
import Darwin
import Foundation

/// A reviewed app can contain directories. Every descendant must be safe to move with it.
struct AppFiles {
    typealias Directory = ReviewedTrash.Directory
    typealias Stamp = ReviewedTrash.Stamp
    typealias Failure = ReviewedTrash.Failure

    let device: dev_t

    func checking<Value>(_ path: String, _ read: () throws -> Value) throws -> Value {
        do { return try read() }
        catch let issue as AppInventory.UnverifiedPath { throw issue }
        catch { throw AppInventory.UnverifiedPath(path: path) }
    }

    func directory(_ path: String) throws -> Directory {
        guard path.utf8.count < MAXPATHLEN else { throw Failure.unsupported }
        errno = 0
        let folder = try Directory(path)
        guard folder.info.st_dev == device, folder.chain.dropFirst().allSatisfy({ $0.device == device }) else { throw Failure.unsupported }
        return folder
    }

    func optionalNames(_ path: String) throws -> [String] {
        try checking(path) {
            let folder: Directory
            do { folder = try directory(path) }
            catch Failure.unavailable where errno == ENOENT { return [] }
            return try names(folder)
        }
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
        let clientFolders = ["contents", "library", "loginitems", "plugins", "xpcservices", "helpers", "extensions"]
        var pending = roots.map { (path: $0, app: String?.none) }
        var unidentified = Set<String>(), identifiers = Set<String>()
        func scan(_ path: String, inside enclosingApp: String?) throws {
            let file = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
            guard file >= 0 else { throw Failure.unavailable }
            var info = stat()
            guard fstat(file, &info) == 0, info.st_dev == device, info.st_flags & UInt32(SF_DATALESS) == 0 else {
                close(file)
                throw Failure.unavailable
            }
            let folder = Leftovers.basename(path).lowercased()
            let app = enclosingApp ?? (folder.hasSuffix(".app") ? path : nil)
            let client = isClient(folder)
            if client { unidentified.insert(path) }
            try entries(file) { name, type in
                var directory = type == DT_DIR, link = type == DT_LNK
                if type == DT_UNKNOWN {
                    var child = stat()
                    guard fstatat(file, name, &child, AT_SYMLINK_NOFOLLOW) == 0 else {
                        throw AppInventory.UnverifiedPath(path: path + "/" + name)
                    }
                    directory = child.st_mode & S_IFMT == S_IFDIR
                    link = child.st_mode & S_IFMT == S_IFLNK
                }
                if link {
                    let child = path + "/" + name
                    guard let app else {
                        if processes.contains(child.lowercased()) { throw AppInventory.UnverifiedPath(path: child, reason: .runningLink) }
                        if Self.linksToFile(file, name) { return }
                        throw AppInventory.UnverifiedPath(path: child)
                    }
                    let lower = name.lowercased()
                    let needsDirectory = isClient(lower) || clientFolders.contains(lower)
                    if needsDirectory || clientFolders.contains(folder) || processes.contains(child.lowercased()) {
                        try checking(child) {
                            let target = try linkedTarget(name, in: path, descriptor: file, app: app, needsDirectory: needsDirectory)
                            let destination = Leftovers.basename(target).lowercased()
                            // Flat client metadata must also be visible under its physical name.
                            guard !isClient(lower) || isClient(destination), lower != "contents" || destination == "contents"
                            else { throw Failure.unsupported }
                        }
                    }
                }
                if directory { pending.append((path + "/" + name, app)) }
                if (client || folder == "contents") && name.lowercased() == "info.plist" {
                    let owner = client ? path : Measure.parent(path)
                    unidentified.remove(owner)
                    if !client && listed.contains(owner) { return }
                    let metadataPath = path + "/" + name
                    let metadata = try plist(metadataPath)
                    guard let identifier = metadata["CFBundleIdentifier"] as? String, identifier.utf8.count <= NAME_MAX, Leftovers.isLabel(identifier)
                    else { throw AppInventory.UnverifiedPath(path: metadataPath) }
                    identifiers.insert(identifier)
                }
            }
        }
        while let (path, app) = pending.popLast() {
            try checking(path) { try scan(path, inside: app) }
        }
        if let missing = unidentified.min(by: Names.codePointOrder) { throw AppInventory.UnverifiedPath(path: missing) }
        return identifiers
    }

    /// Unlike a link to a folder or a missing volume, a link to a regular file cannot hide an app.
    static func linksToFile(_ folder: Int32, _ name: String) -> Bool {
        var target = stat()
        return fstatat(folder, name, &target, 0) == 0 && target.st_mode & S_IFMT == S_IFREG
    }

    // Validate each hop without following it. The physical walk counts the clients once.
    private func linkedTarget(_ name: String, in folder: String, descriptor: Int32, app: String, needsDirectory: Bool) throws -> String {
        var remaining = [String]()
        var links = 0
        func expand(_ file: Int32, _ entry: String) throws {
            links += 1
            guard links <= MAXSYMLINKS else { throw Failure.unsupported }
            var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            let count = readlinkat(file, entry, &buffer, buffer.count)
            guard count > 0, count < buffer.count, let target = String(validatingUTF8: buffer),
                  !Bash.starts(target, "/") else { throw Failure.unsupported }
            for part in target.utf8.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false).reversed() {
                remaining.append(String(decoding: part, as: UTF8.self))
            }
        }
        try expand(descriptor, name)
        var path = folder
        while let part = remaining.popLast() {
            if part.isEmpty || part == "." { continue }
            if part == ".." {
                guard !Leftovers.same(path, app) else { throw Failure.unsupported }
                path = Measure.parent(path)
                continue
            }
            let parent = try directory(path)
            let entry = try stamp(parent, part)
            if entry.mode & S_IFMT == S_IFLNK {
                try expand(parent.descriptor, part)
            } else {
                guard entry.mode & S_IFMT == S_IFDIR || (!needsDirectory && remaining.isEmpty && entry.mode & S_IFMT == S_IFREG)
                else { throw Failure.unsupported }
                path += "/" + part
            }
        }
        return path
    }

    func stamp(_ path: String) throws -> Stamp {
        try checking(path) { try stamp(directory(Measure.parent(path)), Leftovers.basename(path)) }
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
        try checking(path) {
            let parent = try directory(Measure.parent(path)), name = Leftovers.basename(path)
            let entry = try stamp(parent, name)
            guard entry.size <= 4_194_304 else { throw Failure.unsupported }
            var bytes = Data()
            try read(parent, name, entry) { bytes.append($0) }
            guard let info = try PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any] else { throw Failure.unsupported }
            return info
        }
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
