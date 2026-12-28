import CryptoKit
import Darwin
import Foundation

struct StorageChanges {
    let env: Env
    private let name = "storage-changes-v1.json"
    private let limit = 500
    private static let groups: Set<String> = ["children", "large_files", "old_downloads", "installers", "archives"]

    private struct Sample: Codable {
        let key: Data
        let bytes: Int64
    }

    private enum Failure: Error { case unavailable }

    func scan(scope: String, exclusions: ScanExclusions,
              beforeBaselineUpdate: (StorageReport) -> Void = { _ in },
              measure: (StorageWalker) -> StorageReport) throws -> StorageReport {
        Interrupt.check()
        guard !env.underSudo else { throw Failure.unavailable }
        let root = normalized(scope)
        guard !exclusions.excludes(scope), let directory = try? ReviewedTrash.Directory(root) else {
            return measure(StorageWalker(exclusions: exclusions))
        }
        // Create the parents before measuring their allocation, even on the first scan of HOME.
        let state = try ReviewedTrash.Directory(env.stateDir, creatingBelow: env.home)
        guard state.info.st_uid == getuid(), state.info.st_mode & 0o022 == 0 else { throw Failure.unavailable }
        var effective = exclusions
        try effective.add([env.stateDir])
        var initial = stat()
        guard effective.excludes(state.info), fstat(directory.descriptor, &initial) == 0 else { throw Failure.unavailable }
        let expectedRoot = ReviewedTrash.Stamp(initial)
        let excluded = effective.excludes(scope)
        let downloads = env.home + "/Downloads"
        let downloadsID = root == env.home && !effective.excludes(downloads)
            ? try? ReviewedTrash.Directory(downloads).identity : nil
        var report = measure(StorageWalker(exclusions: effective, expectedRoot: expectedRoot))
        report.privateStateExcluded = true
        guard !excluded, !report.incomplete, !report.groups.contains(where: \.incomplete) else { return report }
        beforeBaselineUpdate(report)
        guard report.scope.utf8.elementsEqual(scope.utf8) else { throw Failure.unavailable }
        let indices = report.groups.indices.filter { Self.groups.contains(report.groups[$0].group) }
        guard !indices.isEmpty else { return report }
        guard Set(indices.map { report.groups[$0].group }).count == indices.count,
              indices.allSatisfy({ report.groups[$0].allocatedBytes >= 0 }) else { throw Failure.unavailable }

        // Bump the method when traversal, allocation or filter rules change. NUL separates exact path bytes.
        var context = Data("scan-st_blocks-512-v2\0".utf8)
        context.append(contentsOf: root.utf8)
        context.append(0)
        for path in Set(effective.paths.map { Data(normalized($0).utf8) }).sorted(by: { $0.lexicographicallyPrecedes($1) }) {
            context.append(path)
            context.append(0)
        }

        Interrupt.check()
        // Keep the lock on the directory across atomic replacement of the data file.
        let lock = openat(state.descriptor, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard lock >= 0 else { throw Failure.unavailable }
        defer { close(lock) }
        let start = DispatchTime.now().uptimeNanoseconds
        while flock(lock, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK, DispatchTime.now().uptimeNanoseconds - start < 2_000_000_000 else {
                throw Failure.unavailable
            }
            Interrupt.check()
            usleep(10_000)
        }
        guard stateUnchanged(state), try ReviewedTrash.Stamp(ReviewedTrash.Directory(root).info) == expectedRoot else {
            throw Failure.unavailable
        }
        let previous = state.stamp(name)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var samples = try read(state, previous, encoder)
        context.append(try encoder.encode(expectedRoot.identity))
        var result = report
        for index in indices {
            let group = report.groups[index]
            let path = normalized(group.scope)
            var input = context + Data(group.group.utf8) + Data(path.utf8)
            if !path.utf8.elementsEqual(root.utf8) {
                guard group.group == "old_downloads", root == env.home else { throw Failure.unavailable }
                guard let downloadsID else {
                    result.groups[index].baselineMissing = true
                    continue
                }
                guard try ReviewedTrash.Directory(path).identity == downloadsID else { throw Failure.unavailable }
                input.append(try encoder.encode(downloadsID))
            }
            let key = Data(SHA256.hash(data: input))
            if let match = samples.firstIndex(where: { $0.key == key }) {
                result.groups[index].deltaBytes = group.allocatedBytes - samples.remove(at: match).bytes
                result.groups[index].baselineMissing = false
            } else {
                result.groups[index].deltaBytes = nil
                result.groups[index].baselineMissing = true
            }
            samples.append(Sample(key: key, bytes: group.allocatedBytes))
        }
        Interrupt.check()
        try save(encoder.encode(samples.suffix(limit)), state, previous)
        return result
    }

    private func normalized(_ path: String) -> String {
        guard path.hasPrefix("/") else { return path }
        let parts = path.utf8.split(separator: UInt8(ascii: "/")).filter { !$0.elementsEqual(".".utf8) }
        return "/" + parts.map { String(decoding: $0, as: UTF8.self) }.joined(separator: "/")
    }

    private func stateUnchanged(_ state: ReviewedTrash.Directory) -> Bool {
        guard let directory = try? ReviewedTrash.Directory(env.stateDir) else { return false }
        return directory.chain == state.chain && directory.info.st_uid == state.info.st_uid
            && directory.info.st_mode == state.info.st_mode
    }

    private func read(_ state: ReviewedTrash.Directory, _ previous: ReviewedTrash.Stamp?, _ encoder: JSONEncoder) throws -> [Sample] {
        guard let previous else {
            guard state.vacant(name) else { throw Failure.unavailable }
            return []
        }
        guard previous.owner == getuid(), previous.mode == S_IFREG | 0o600, previous.links == 1,
              previous.flags & UInt32(SF_DATALESS) == 0, previous.size > 0, previous.size <= 128 * 1024 else {
            throw Failure.unavailable
        }
        let file = openat(state.descriptor, name, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { throw Failure.unavailable }
        defer { close(file) }
        var info = stat()
        var data = Data(count: Int(previous.size))
        guard fstat(file, &info) == 0, ReviewedTrash.Stamp(info) == previous,
              data.withUnsafeMutableBytes({ Darwin.read(file, $0.baseAddress, $0.count) }) == previous.size,
              let samples = try? JSONDecoder().decode([Sample].self, from: data),
              !samples.isEmpty, samples.count <= limit, Set(samples.map(\.key)).count == samples.count,
              samples.allSatisfy({ $0.key.count == SHA256.byteCount && $0.bytes >= 0 }),
              // JSONDecoder ignores unknown and duplicate fields. Never overwrite a foreign format.
              try encoder.encode(samples) == data else { throw Failure.unavailable }
        return samples
    }

    private func save(_ data: Data, _ state: ReviewedTrash.Directory, _ previous: ReviewedTrash.Stamp?) throws {
        let temporary = name + "." + UUID().uuidString
        let directory = state.descriptor
        let file = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW_ANY, 0o600)
        guard file >= 0 else { throw Failure.unavailable }
        let written = data.withUnsafeBytes { write(file, $0.baseAddress, $0.count) }
        var info = stat()
        let valid = fstat(file, &info) == 0 && info.st_mode == S_IFREG | 0o600 && info.st_nlink == 1 && fsync(file) == 0
        let closed = close(file) == 0
        let flags = previous == nil ? RENAME_EXCL : 0
        guard valid, closed, written == data.count, state.stamp(name) == previous,
              stateUnchanged(state),
              state.stamp(temporary) == ReviewedTrash.Stamp(info),
              renameatx_np(directory, temporary, directory, name, UInt32(flags | RENAME_NOFOLLOW_ANY)) == 0
        else {
            if state.stamp(temporary)?.identity == ReviewedTrash.Identity(info) { unlinkat(directory, temporary, 0) }
            throw Failure.unavailable
        }
    }
}
