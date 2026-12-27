import CryptoKit
import Darwin
import Foundation

private struct DuplicateFile {
    let item: StorageItem
    let stamp: ReviewedTrash.Stamp
    let ancestors: [ReviewedTrash.Identity]

    func parent() -> ReviewedTrash.Directory? {
        let folder = Measure.parent(item.path)
        guard let parent = try? ReviewedTrash.Directory(folder.isEmpty ? "/" : folder),
              parent.chain == ancestors, parent.stamp(SafePaths.lastName(item.path)) == stamp else { return nil }
        return parent
    }

    func openFile() -> Int32? {
        guard let parent = parent() else { return nil }
        let descriptor = openat(parent.descriptor, SafePaths.lastName(item.path), O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        guard matches(descriptor) else {
            close(descriptor)
            return nil
        }
        return descriptor
    }

    func matches(_ descriptor: Int32) -> Bool {
        var info = stat()
        guard fstat(descriptor, &info) == 0, ReviewedTrash.Stamp(info) == stamp,
              info.st_blocks == item.allocatedBytes / 512 else { return false }
        let forkSize = fgetxattr(descriptor, XATTR_RESOURCEFORK_NAME, nil, 0, 0, 0)
        guard forkSize == 0 || (forkSize < 0 && errno == ENOATTR) else { return false }
        return withUnsafeTemporaryAllocation(of: CChar.self, capacity: Int(MAXPATHLEN)) { buffer in
            fcntl(descriptor, F_GETPATH, buffer.baseAddress!) == 0 && strcmp(buffer.baseAddress!, item.path) == 0
        }
    }
}

extension StorageWalker {
    func duplicates(scope: String, read: (Int32, UnsafeMutableRawPointer, Int) -> Int = Darwin.read) -> StorageReport {
        let start = DispatchTime.now().uptimeNanoseconds
        var report = StorageReport(scope: scope)
        func stopped() -> Bool {
            Interrupt.check()
            guard seconds > 0, (DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000 >= UInt64(seconds) else { return false }
            report.incomplete = true
            return true
        }

        // A provider can evict a file between the metadata check and a read.
        let policy = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
        let previous = getiopolicy_np(policy, IOPOL_SCOPE_THREAD)
        guard previous >= 0, setiopolicy_np(policy, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0 else {
            return StorageReport(scope: scope, incomplete: true)
        }
        defer { setiopolicy_np(policy, IOPOL_SCOPE_THREAD, previous) }

        var sizes = [Int64: [DuplicateFile]]()
        var folder = "", ancestors = [ReviewedTrash.Identity]()
        let status = walk(scope: scope, skipped: { report.skipped.insert($0) }) { item, info, _ in
            guard info.st_mode & S_IFMT == S_IFREG, item.logicalBytes > 0 else { return }
            let parent = Measure.parent(item.path)
            if ancestors.isEmpty || !folder.utf8.elementsEqual(parent.utf8) {
                guard let directory = try? ReviewedTrash.Directory(parent.isEmpty ? "/" : parent), !exclusions.excludes(item.path) else {
                    report.incomplete = true
                    return
                }
                folder = parent
                ancestors = directory.chain
            }
            sizes[item.logicalBytes, default: []].append(DuplicateFile(item: item, stamp: .init(info), ancestors: ancestors))
        }
        if status.incomplete { report.incomplete = true }
        report.rootUnavailable = status == .unavailable

        var first = [UInt8](repeating: 0, count: 256 * 1024), second = first
        func load(_ file: DuplicateFile, _ descriptor: Int32, into buffer: inout [UInt8], count: Int) -> Bool {
            buffer.withUnsafeMutableBytes { bytes in
                var offset = 0
                while offset < count {
                    // A directory can be replaced while the leaf keeps its inode and absolute path.
                    guard !stopped(), file.parent() != nil, file.matches(descriptor) else { return false }
                    let received = read(descriptor, bytes.baseAddress! + offset, count - offset)
                    if received < 0 && errno == EINTR { continue }
                    guard received > 0 else { return false }
                    offset += received
                }
                return true
            }
        }

        func digest(_ file: DuplicateFile) -> SHA256.Digest? {
            guard let descriptor = file.openFile() else { return nil }
            defer { close(descriptor) }
            var hash = SHA256(), remaining = file.item.logicalBytes
            while remaining > 0 {
                let count = min(first.count, Int(remaining))
                guard load(file, descriptor, into: &first, count: count) else { return nil }
                first.withUnsafeBytes { hash.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0[..<count])) }
                remaining -= Int64(count)
            }
            return file.matches(descriptor) ? hash.finalize() : nil
        }

        enum Comparison { case equal, different, invalidReference, invalidCandidate }
        func compare(_ reference: DuplicateFile, _ candidate: DuplicateFile) -> Comparison {
            guard let left = reference.openFile() else { return .invalidReference }
            defer { close(left) }
            guard let right = candidate.openFile() else { return .invalidCandidate }
            defer { close(right) }
            var remaining = reference.item.logicalBytes
            while remaining > 0 {
                let count = min(first.count, Int(remaining))
                guard load(reference, left, into: &first, count: count) else { return .invalidReference }
                guard load(candidate, right, into: &second, count: count) else { return .invalidCandidate }
                if memcmp(first, second, count) != 0 { break }
                remaining -= Int64(count)
            }
            guard reference.matches(left) else { return .invalidReference }
            guard candidate.matches(right) else { return .invalidCandidate }
            return remaining == 0 ? .equal : .different
        }

        var matches = [[DuplicateFile]]()
        func verify(_ files: [DuplicateFile], hashed: Bool) {
            var members = [DuplicateFile]()
            for file in files {
                while let reference = members.last {
                    if stopped() { return }
                    switch compare(reference, file) {
                    case .equal: members.append(file)
                    case .different: if hashed { report.incomplete = true }
                    case .invalidCandidate: report.incomplete = true
                    case .invalidReference:
                        report.incomplete = true
                        members.removeLast()
                        continue
                    }
                    break
                }
                if members.isEmpty { members.append(file) }
            }
            if members.count > 1 { matches.append(members) }
        }

        for files in sizes.values {
            if stopped() { return report }
            guard files.count > 1 else { continue }
            if files.count == 2 {
                verify(files, hashed: false)
                continue
            }
            var hashes = [SHA256.Digest: [DuplicateFile]]()
            for file in files {
                if stopped() { return report }
                if let key = digest(file) { hashes[key, default: []].append(file) }
                else { report.incomplete = true }
            }
            for bucket in hashes.values {
                if stopped() { return report }
                if bucket.count > 1 { verify(bucket, hashed: true) }
            }
        }

        // A later comparison can invalidate an earlier match.
        for members in matches {
            var group = StorageGroup(group: "duplicates", scope: scope)
            for file in members {
                if stopped() { return StorageReport(scope: scope, incomplete: true, skipped: report.skipped) }
                guard let descriptor = file.openFile() else {
                    report.incomplete = true
                    continue
                }
                close(descriptor)
                let item = file.item
                guard group.logicalBytes <= Int64.max - item.logicalBytes, group.allocatedBytes <= Int64.max - item.allocatedBytes else {
                    report.incomplete = true
                    continue
                }
                group.logicalBytes += item.logicalBytes
                group.allocatedBytes += item.allocatedBytes
                group.items.append(item)
            }
            guard group.items.count > 1 else { continue }
            group.items.sort { $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) }
            report.groups.append(group)
        }
        report.groups.sort { left, right in
            let first = left.items[0], second = right.items[0]
            if first.logicalBytes != second.logicalBytes { return first.logicalBytes > second.logicalBytes }
            return first.path.utf8.lexicographicallyPrecedes(second.path.utf8)
        }
        if stopped() { return StorageReport(scope: scope, incomplete: true, skipped: report.skipped) }
        return report
    }
}
