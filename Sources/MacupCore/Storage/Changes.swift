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

    func record(_ report: StorageReport, exclusions: ScanExclusions) throws -> StorageReport {
        guard !report.incomplete, !report.groups.contains(where: \.incomplete),
              !exclusions.excludes(report.scope) else { return report }
        let indices = report.groups.indices.filter { Self.groups.contains(report.groups[$0].group) }
        guard !indices.isEmpty else { return report }
        guard !env.underSudo, Set(indices.map { report.groups[$0].group }).count == indices.count,
              indices.allSatisfy({ report.groups[$0].allocatedBytes >= 0 }) else { throw Failure.unavailable }

        // Bump the method when traversal, allocation or filter rules change. NUL separates exact path bytes.
        var context = Data("scan-st_blocks-512-v1\0".utf8)
        func pathKey(_ path: String) -> Data {
            var key = Data()
            for part in path.utf8.split(separator: UInt8(ascii: "/")) where !part.elementsEqual(".".utf8) {
                key.append(UInt8(ascii: "/"))
                key.append(contentsOf: part)
            }
            key.append(0)
            return key
        }
        context.append(pathKey(report.scope))
        for path in Set(exclusions.paths.map(pathKey)).sorted(by: { $0.lexicographicallyPrecedes($1) }) {
            context.append(path)
        }

        Interrupt.check()
        let state = try ReviewedTrash.Directory(env.stateDir, creatingBelow: env.home)
        guard state.info.st_uid == getuid(), state.info.st_mode & 0o022 == 0 else { throw Failure.unavailable }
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
        let previous = state.stamp(name)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var samples = try read(state, previous, encoder)
        var result = report
        for index in indices {
            let group = report.groups[index]
            let key = Data(SHA256.hash(data: context + Data(group.group.utf8) + pathKey(group.scope)))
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
              (try? ReviewedTrash.Directory(env.stateDir))?.chain == state.chain,
              state.stamp(temporary) == ReviewedTrash.Stamp(info),
              renameatx_np(directory, temporary, directory, name, UInt32(flags | RENAME_NOFOLLOW_ANY)) == 0
        else {
            if state.stamp(temporary)?.identity == ReviewedTrash.Identity(info) { unlinkat(directory, temporary, 0) }
            throw Failure.unavailable
        }
    }
}
