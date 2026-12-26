import Darwin

extension ReviewedTrash {
    struct Identity: Codable, Hashable {
        let device: dev_t
        let inode: ino_t
        let birth: Int
        let birthNanos: Int

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
            birth = info.st_birthtimespec.tv_sec
            birthNanos = info.st_birthtimespec.tv_nsec
        }
    }

    struct Stamp: Codable, Equatable {
        let identity: Identity
        let mode: mode_t
        let owner: uid_t
        let links: nlink_t
        let flags: UInt32
        let size: off_t
        let modified: Int
        let modifiedNanos: Int
        var changed: Int
        var changedNanos: Int

        init(_ info: stat) {
            identity = Identity(info)
            mode = info.st_mode
            owner = info.st_uid
            links = info.st_nlink
            flags = info.st_flags
            size = info.st_size
            modified = info.st_mtimespec.tv_sec
            modifiedNanos = info.st_mtimespec.tv_nsec
            changed = info.st_ctimespec.tv_sec
            changedNanos = info.st_ctimespec.tv_nsec
        }

        func matchesMove(_ current: Stamp?) -> Bool {
            // A rename updates ctime. The vnode watch covers writes during the move.
            guard var current else { return false }
            current.changed = changed
            current.changedNanos = changedNanos
            return self == current
        }
    }

    final class Directory {
        private static let flags = O_SEARCH | O_CLOEXEC | O_NOFOLLOW_ANY
        let descriptor: Int32
        let chain: [Identity]
        let info: stat
        var identity: Identity { Identity(info) }

        static func valid(_ path: String) -> Bool {
            guard path.utf8.first == UInt8(ascii: "/"), !path.utf8.contains(0) else { return false }
            return path == "/" || path.utf8.dropFirst().split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false).allSatisfy {
                !$0.isEmpty && !$0.elementsEqual(".".utf8) && !$0.elementsEqual("..".utf8)
            }
        }

        init(_ path: String, creatingBelow home: String? = nil, personal: Bool = false) throws {
            guard Self.valid(path) else { throw Failure.invalidPath }
            var current = open("/", Self.flags)
            guard current >= 0 else { throw Failure.unavailable }
            var info = stat()
            var chain: [Identity] = []
            do {
                guard fstat(current, &info) == 0 else { throw Failure.unavailable }
                chain.append(Identity(info))
                let homeDepth = home?.utf8.split(separator: UInt8(ascii: "/")).count
                for part in path.utf8.split(separator: UInt8(ascii: "/")) {
                    let name = String(decoding: part, as: UTF8.self)
                    if let homeDepth, chain.count > homeDepth {
                        guard mkdirat(current, name, 0o700) == 0 || errno == EEXIST else { throw Failure.keyUnavailable }
                    }
                    let next = openat(current, name, Self.flags)
                    guard next >= 0 else { throw Failure.unavailable }
                    close(current)
                    current = next
                    guard fstat(current, &info) == 0, info.st_flags & UInt32(SF_DATALESS) == 0 else { throw Failure.unavailable }
                    if personal {
                        let prefix = String(decoding: path.utf8[..<part.endIndex], as: UTF8.self)
                        guard StorageWalker.matches(current, prefix) else { throw Failure.changed }
                        guard StorageWalker.package(name, current) == false else { throw Failure.unsupported }
                    }
                    chain.append(Identity(info))
                }
            } catch {
                close(current)
                throw error
            }
            descriptor = current
            self.chain = chain
            self.info = info
        }

        init(recovery name: String, in parent: Directory) throws {
            guard mkdirat(parent.descriptor, name, 0o700) == 0 else { throw Failure.moveFailed }
            descriptor = openat(parent.descriptor, name, Self.flags)
            guard descriptor >= 0 else { throw Failure.moveFailed }
            var info = stat()
            guard fstat(descriptor, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o077 == 0,
                  info.st_dev == parent.info.st_dev else {
                close(descriptor)
                throw Failure.moveFailed
            }
            chain = parent.chain + [Identity(info)]
            self.info = info
        }

        deinit { close(descriptor) }

        func stamp(_ name: String) -> Stamp? {
            var info = stat()
            guard fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
            return Stamp(info)
        }

        func vacant(_ name: String) -> Bool {
            stamp(name) == nil && errno == ENOENT
        }
    }

    final class Watch {
        let item: Stamp
        private let file: Int32
        private let queue: Int32

        var path: String? {
            var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            guard fcntl(file, F_GETPATH, &buffer) == 0 else { return nil }
            return String(validatingUTF8: buffer)
        }

        func exactPath(_ name: String) -> String? {
            guard let path, SafePaths.lastName(path).utf8.elementsEqual(name.utf8) else { return nil }
            return path
        }

        init(parent: Directory, name: String, expected: Stamp) throws {
            item = expected
            file = openat(parent.descriptor, name, O_EVTONLY | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK)
            guard file >= 0 else { throw Failure.unavailable }
            queue = kqueue()
            guard queue >= 0 else { close(file); throw Failure.unavailable }
            let mask = NOTE_WRITE | NOTE_EXTEND | NOTE_ATTRIB | NOTE_DELETE | NOTE_LINK | NOTE_REVOKE
            var change = kevent(ident: UInt(file), filter: Int16(EVFILT_VNODE), flags: UInt16(EV_ADD),
                                fflags: UInt32(mask), data: 0, udata: nil)
            var info = stat()
            guard kevent(queue, &change, 1, nil, 0, nil) == 0, fstat(file, &info) == 0, Stamp(info) == expected else {
                close(queue)
                close(file)
                throw Failure.changed
            }
        }

        deinit {
            close(queue)
            close(file)
        }

        var unchanged: Bool {
            var event = kevent(), timeout = timespec()
            return kevent(queue, nil, 0, &event, 1, &timeout) == 0
        }
    }
}
