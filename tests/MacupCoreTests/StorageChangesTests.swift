import CryptoKit
import Darwin
import XCTest
@testable import MacupCore

final class StorageChangesTests: XCTestCase {
    private let files = FileManager.default
    private let home = "/private/tmp/changes-" + UUID().uuidString
    private var scope: String { home + "/Downloads" }
    private var env: Env { get throws { try Env(["HOME": home]) } }
    private var store: String { get throws { try env.stateDir + "/storage-changes-v1.json" } }

    override func setUpWithError() throws {
        try files.createDirectory(atPath: scope, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try files.removeItem(atPath: home)
    }

    private func record(_ report: StorageReport, excluding paths: [String] = []) throws -> StorageReport {
        try StorageChanges(env: env).record(report, exclusions: ScanExclusions(paths: paths))
    }

    private func sample(_ bytes: Int64, group: String = "children", in root: String? = nil) -> StorageReport {
        let path = root ?? scope
        return StorageReport(scope: path, groups: [StorageGroup(group: group, scope: path, allocatedBytes: bytes)])
    }

    func testScanIsReadOnlyUntilRequestedAndChangesUseUncappedAllocation() throws {
        let walker = try StorageWalker(exclusions: ScanExclusions(paths: []))
        for number in 0...100 {
            try Data([42]).write(to: URL(fileURLWithPath: scope + "/file-\(number)"))
        }
        let initial = walker.scan(scope: scope)
        XCTAssertTrue(initial.groups[0].truncated)
        XCTAssertFalse(initial.json.contains("baseline_missing"))
        XCTAssertFalse(files.fileExists(atPath: try env.stateDir))
        let first = try record(initial)
        XCTAssertTrue(first.json.contains("\"baseline_missing\":true"))
        XCTAssertNil(first.groups[0].deltaBytes)
        let path = scope + "/personal\t雪\n"
        try Data(repeating: 42, count: 7).write(to: URL(fileURLWithPath: path))
        var info = stat()
        XCTAssertEqual(lstat(path, &info), 0)
        let bytes = info.st_blocks * 512
        XCTAssertGreaterThan(bytes, 7)
        let growth = try record(walker.scan(scope: scope))
        XCTAssertEqual(growth.groups[0].deltaBytes, bytes)
        XCTAssertFalse(growth.groups[0].baselineMissing)
        XCTAssertEqual(try record(walker.scan(scope: scope)).groups[0].deltaBytes, 0)
        try files.removeItem(atPath: path)
        XCTAssertTrue(try record(walker.scan(scope: scope)).json.contains("\"delta_bytes\":-\(bytes)"))
        XCTAssertFalse(files.fileExists(atPath: try env.history))
        XCTAssertFalse(try String(contentsOfFile: store, encoding: .utf8).contains("personal"))
    }

    func testScopeExclusionsAndGroupScopeAreIndependentAndPrivate() throws {
        let first = scope + "/private\nfolder", second = scope + "/secret"
        for path in [first, second] { try files.createDirectory(atPath: path, withIntermediateDirectories: false) }
        let report = sample(10, group: "old_downloads")
        XCTAssertTrue(try record(report, excluding: [first, second]).groups[0].baselineMissing)
        XCTAssertTrue(try record(report, excluding: [first]).groups[0].baselineMissing)
        var different = report
        different.groups[0] = StorageGroup(group: "old_downloads", scope: home)
        XCTAssertTrue(try record(different, excluding: [first, second]).groups[0].baselineMissing)
        let other = StorageReport(scope: home, groups: report.groups)
        XCTAssertTrue(try record(other, excluding: [first, second]).groups[0].baselineMissing)
        let again = try record(report, excluding: [second, first + "/.", second + "/"])
        XCTAssertEqual(again.groups[0].deltaBytes, 0)
        let data = try String(contentsOfFile: store, encoding: .utf8)
        for text in [home, "Downloads", "private", "secret", "old_downloads"] {
            XCTAssertFalse(data.contains(text))
        }
        var info = stat()
        XCTAssertEqual(lstat(try store, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o600)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: env.stateDir), ["storage-changes-v1.json"])
    }

    func testNoSampleForExcludedRootOrPartialOrFailedScan() throws {
        let exclusions = try ScanExclusions(paths: [home])
        let excluded = StorageWalker(exclusions: exclusions).scan(scope: scope)
        XCTAssertFalse(excluded.incomplete)
        XCTAssertEqual(try StorageChanges(env: env).record(excluded, exclusions: exclusions).json, excluded.json)
        let failed = try StorageWalker(exclusions: ScanExclusions(paths: [])).scan(scope: scope + "/missing")
        XCTAssertTrue(failed.incomplete)
        XCTAssertEqual(try record(failed).json, failed.json)
        XCTAssertFalse(files.fileExists(atPath: try env.stateDir))
        _ = try record(sample(50))
        var partial = sample(0)
        partial.groups.append(StorageGroup(group: "archives", scope: scope, incomplete: true))
        XCTAssertEqual(try record(partial).json, partial.json)
        partial.groups.removeLast()
        partial.incomplete = true
        XCTAssertEqual(try record(partial).json, partial.json)
        XCTAssertEqual(try record(sample(55)).groups[0].deltaBytes, 5)
    }

    func testOnlyStableLabelsAndNoLegacyHistoryMigration() throws {
        try files.createDirectory(atPath: env.stateDir, withIntermediateDirectories: true)
        let old = Data("2020-01-01 10:00,clean,123,999,73,0,0,0,0,5,0\n".utf8)
        let history = try URL(fileURLWithPath: env.history)
        try old.write(to: history)
        let unknown = sample(200, group: "renamed/" + scope)
        XCTAssertEqual(try record(unknown).json, unknown.json)
        XCTAssertFalse(files.fileExists(atPath: try store))
        let labels = ["children", "large_files", "old_downloads", "installers", "archives"]
        let groups = labels.enumerated().map { StorageGroup(group: $0.element, scope: scope, allocatedBytes: Int64($0.offset)) }
        let report = StorageReport(scope: scope, groups: groups)
        XCTAssertTrue(try record(report).groups.allSatisfy(\.baselineMissing))
        let reversed = StorageReport(scope: scope, groups: groups.reversed())
        XCTAssertTrue(try record(reversed).groups.allSatisfy { $0.deltaBytes == 0 })
        XCTAssertEqual(try Data(contentsOf: history), old)
    }

    func testInvalidStoresArePreservedWithoutDeltas() throws {
        _ = try record(sample(1))
        let url = try URL(fileURLWithPath: store)
        let valid = try Data(contentsOf: url)
        var negative = try XCTUnwrap(JSONSerialization.jsonObject(with: valid) as? [[String: Any]])
        negative[0]["bytes"] = -1
        let foreign = Data(String(decoding: valid, as: UTF8.self).replacingOccurrences(of: "{", with: "{\"extra\":7,").utf8)
        for data in [Data(), foreign, Data("not json".utf8), try JSONSerialization.data(withJSONObject: negative),
                     Data(repeating: 0, count: 128 * 1024 + 1)] {
            try data.write(to: url)
            XCTAssertThrowsError(try record(sample(2)))
            XCTAssertEqual(try Data(contentsOf: url), data)
        }
    }

    func testOtherMeasurementMethodHasNoBaseline() throws {
        _ = try record(sample(500))
        let url = try URL(fileURLWithPath: store)
        let current = try Data(contentsOf: url)
        func key(_ method: String) -> String {
            let input = Data("\(method)\0\(scope)\0children\(scope)\0".utf8)
            return Data(SHA256.hash(data: input)).base64EncodedString()
        }
        let old = String(decoding: current, as: UTF8.self)
            .replacingOccurrences(of: key("scan-st_blocks-512-v1"), with: key("scan-logical-v1"))
        XCTAssertNotEqual(current, Data(old.utf8))
        try Data(old.utf8).write(to: url)
        let result = try record(sample(1))
        XCTAssertTrue(result.groups[0].baselineMissing)
        XCTAssertNil(result.groups[0].deltaBytes)
    }

    func testDeniedReplacementDoesNotAdvanceTheBaseline() throws {
        guard getuid() != 0 else { throw XCTSkip("Root can write through directory permissions") }
        _ = try record(sample(10))
        let state = try env.stateDir
        XCTAssertEqual(chmod(state, 0o500), 0)
        defer { chmod(state, 0o700) }
        XCTAssertThrowsError(try record(sample(50)))
        XCTAssertEqual(chmod(state, 0o700), 0)
        XCTAssertEqual(try record(sample(8)).groups[0].deltaBytes, -2)
    }

    func testRefusesUnsafeStateAndLeavesOriginalBaselineIntact() throws {
        _ = try record(sample(10))
        let state = try env.stateDir, path = try store
        let saved = path + ".saved"
        try files.moveItem(atPath: path, toPath: saved)
        XCTAssertEqual(symlink(saved, path), 0)
        XCTAssertThrowsError(try record(sample(30)))
        XCTAssertEqual(unlink(path), 0)
        XCTAssertEqual(link(saved, path), 0)
        XCTAssertThrowsError(try record(sample(30)))
        XCTAssertEqual(unlink(path), 0)
        XCTAssertEqual(mkfifo(path, 0o600), 0)
        XCTAssertThrowsError(try record(sample(30)))
        XCTAssertEqual(unlink(path), 0)
        try files.moveItem(atPath: saved, toPath: path)
        for mode: mode_t in [0o644, 0o400] {
            XCTAssertEqual(chmod(path, mode), 0)
            XCTAssertThrowsError(try record(sample(30)))
        }
        XCTAssertEqual(chmod(path, 0o600), 0)
        XCTAssertEqual(chmod(state, 0o777), 0)
        XCTAssertThrowsError(try record(sample(30)))
        XCTAssertEqual(chmod(state, 0o700), 0)
        let library = home + "/Library"
        try files.moveItem(atPath: library, toPath: library + "-saved")
        XCTAssertEqual(symlink(library + "-saved", library), 0)
        XCTAssertThrowsError(try record(sample(30)))
        XCTAssertEqual(unlink(library), 0)
        try files.moveItem(atPath: library + "-saved", toPath: library)
        XCTAssertEqual(try record(sample(12)).groups[0].deltaBytes, 2)
    }

    func testConcurrentWritersKeepEveryScope() throws {
        let reports = try (1...12).map { number in
            let root = scope + "/\(number)"
            try files.createDirectory(atPath: root, withIntermediateDirectories: false)
            return sample(Int64(number), in: root)
        }
        DispatchQueue.concurrentPerform(iterations: reports.count) { index in
            do {
                let first = try record(reports[index])
                XCTAssertTrue(first.groups[0].baselineMissing)
            } catch { XCTFail("Concurrent update failed: \(error)") }
        }
        for report in reports {
            XCTAssertEqual(try record(report).groups[0].deltaBytes, 0)
        }
    }

    func testEvictsLeastRecentlyUpdatedGroups() throws {
        let labels = ["children", "large_files", "old_downloads", "installers", "archives"]
        func scan(_ number: Int) throws -> StorageReport {
            let root = scope + "/\(number)"
            try files.createDirectory(atPath: root, withIntermediateDirectories: true)
            let groups = labels.map { StorageGroup(group: $0, scope: root) }
            return try record(StorageReport(scope: root, groups: groups))
        }
        for number in 1...100 { _ = try scan(number) }
        XCTAssertTrue(try scan(1).groups.allSatisfy { $0.deltaBytes == 0 })
        _ = try scan(101)
        XCTAssertTrue(try scan(1).groups.allSatisfy { $0.deltaBytes == 0 })
        XCTAssertTrue(try scan(2).groups.allSatisfy(\.baselineMissing))
    }
}
