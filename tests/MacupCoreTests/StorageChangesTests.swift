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
        try StorageChanges(env: env).scan(scope: report.scope, exclusions: ScanExclusions(paths: paths)) { _ in report }
    }

    private func sample(_ bytes: Int64, group: String = "children", in root: String? = nil) -> StorageReport {
        let path = root ?? scope
        return StorageReport(scope: path, groups: [StorageGroup(group: group, scope: path, allocatedBytes: bytes)])
    }

    private func scan(_ root: String, excluding paths: [String] = []) throws -> StorageReport {
        try StorageChanges(env: env).scan(scope: root, exclusions: ScanExclusions(paths: paths)) {
            $0.scan(scope: root)
        }
    }

    func testEmptyHomeDoesNotCountTheBaselineOnRepeatScans() throws {
        try files.removeItem(atPath: scope)
        let first = try scan(home)
        XCTAssertTrue(first.groups[0].baselineMissing)
        XCTAssertTrue(first.json.contains("\"private_state_excluded\":true"))
        XCTAssertTrue(files.fileExists(atPath: try store))
        let second = try scan(home)
        XCTAssertEqual(second.groups[0].allocatedBytes, first.groups[0].allocatedBytes)
        XCTAssertEqual(second.groups[0].deltaBytes, 0)
    }

    func testPackageGrowthStaysOutOfComparisons() throws {
        let package = scope + "/Editor.app"
        try files.createDirectory(atPath: package, withIntermediateDirectories: false)
        let first = try scan(scope)
        XCTAssertTrue(first.groups[0].baselineMissing)
        try Data(repeating: 42, count: 8192).write(to: URL(fileURLWithPath: package + "/payload"))
        let second = try scan(scope)
        XCTAssertTrue(second.json.contains("\"skipped_packages\":true"))
        XCTAssertTrue(second.privateStateExcluded)
        XCTAssertEqual(second.groups[0].deltaBytes, 0)
        XCTAssertTrue(second.groups[0].items.isEmpty)
        XCTAssertTrue(try scan(package).incomplete)
    }

    func testReplacedRootDoesNotInheritTheOriginalAllocation() throws {
        try Data(repeating: 42, count: 1_048_576).write(to: URL(fileURLWithPath: scope + "/file"))
        let original = try scan(scope)
        XCTAssertGreaterThan(original.groups[0].allocatedBytes, 0)
        try files.moveItem(atPath: scope, toPath: scope + "-original")
        try files.createDirectory(atPath: scope, withIntermediateDirectories: false)
        let replaced = try scan(scope)
        XCTAssertTrue(replaced.groups[0].baselineMissing)
        XCTAssertNil(replaced.groups[0].deltaBytes)
        XCTAssertEqual(try scan(scope).groups[0].deltaBytes, 0)
    }

    func testRootReplacedOnlyForTheWalkCannotAdvanceTheBaseline() throws {
        try Data([1]).write(to: URL(fileURLWithPath: scope + "/file"))
        let saved = scope + "-original"
        let changes = try StorageChanges(env: env)
        for root in [scope, home] {
            _ = try scan(root)
            let result = try changes.scan(scope: root, exclusions: ScanExclusions(paths: [])) { walker in
                XCTAssertEqual(rename(scope, saved), 0)
                XCTAssertEqual(mkdir(scope, 0o700), 0)
                let report = walker.scan(scope: root)
                XCTAssertEqual(rmdir(scope), 0)
                XCTAssertEqual(rename(saved, scope), 0)
                return report
            }
            XCTAssertTrue(result.incomplete)
            XCTAssertNil(result.groups[0].deltaBytes)
            XCTAssertEqual(try scan(root).groups[0].deltaBytes, 0)
        }
    }

    func testReplacementAfterMeasurementLeavesTheLastSampleIntact() throws {
        _ = try scan(scope)
        let saved = scope + "-original"
        let changes = try StorageChanges(env: env)
        let original = try Data(contentsOf: URL(fileURLWithPath: store))
        try Data([1]).write(to: URL(fileURLWithPath: scope + "/file"))
        XCTAssertThrowsError(try changes.scan(scope: scope, exclusions: ScanExclusions(paths: [])) { walker in
            let report = walker.scan(scope: scope)
            XCTAssertEqual(rename(scope, saved), 0)
            XCTAssertEqual(mkdir(scope, 0o700), 0)
            return report
        })
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: store)), original)
    }

    func testReplacedDownloadsDoesNotInheritItsGroupBaselineUnderHome() throws {
        let report = StorageReport(scope: home, groups: [
            StorageGroup(group: "children", scope: home),
            StorageGroup(group: "old_downloads", scope: scope, allocatedBytes: 512)
        ])
        _ = try record(report)
        try files.moveItem(atPath: scope, toPath: scope + "-original")
        try files.createDirectory(atPath: scope, withIntermediateDirectories: false)
        let replaced = try record(report)
        XCTAssertEqual(replaced.groups[0].deltaBytes, 0)
        XCTAssertTrue(replaced.groups[1].baselineMissing)
        XCTAssertNil(replaced.groups[1].deltaBytes)
    }

    func testAddingStateKeepsExcludedIdentitiesNamesAndSiblings() throws {
        let state = try env.stateDir
        let parent = Measure.parent(state)
        let excluded = parent + "/secret"
        try files.createDirectory(atPath: excluded, withIntermediateDirectories: true)
        let exclusions = try ScanExclusions(paths: [excluded])
        try files.moveItem(atPath: excluded, toPath: excluded + "-original")
        for folder in [state, state + "2", excluded] {
            try files.createDirectory(atPath: folder, withIntermediateDirectories: false)
            try Data([1]).write(to: URL(fileURLWithPath: folder + "/file"))
        }
        let result = try StorageChanges(env: env).scan(scope: parent, exclusions: exclusions) { walker in
            walker.scan(scope: parent)
        }
        XCTAssertFalse(result.incomplete)
        XCTAssertEqual(result.groups[0].items.map(\.path), [state + "2"])
        let plain = StorageWalker(exclusions: exclusions).scan(scope: parent)
        XCTAssertFalse(plain.json.contains("private_state_excluded"))
        XCTAssertEqual(Set(plain.groups[0].items.map(\.path)), [state, state + "2"])
    }

    func testPrivateStateAndItsDescendantsAreExcludedRoots() throws {
        let state = try env.stateDir
        XCTAssertTrue(try scan(state).incomplete)
        XCTAssertFalse(files.fileExists(atPath: state))
        _ = try scan(scope)
        let child = state + "/child"
        try files.createDirectory(atPath: child, withIntermediateDirectories: false)
        try Data([1]).write(to: URL(fileURLWithPath: child + "/private"))
        let original = try Data(contentsOf: URL(fileURLWithPath: store))
        for root in [state, child] {
            let result = try scan(root)
            XCTAssertTrue(result.privateStateExcluded)
            XCTAssertFalse(result.incomplete)
            XCTAssertTrue(result.groups[0].items.isEmpty)
            XCTAssertFalse(result.groups[0].baselineMissing)
            XCTAssertNil(result.groups[0].deltaBytes)
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: store)), original)
        }
    }

    func testUnsafeStateAfterTheWalkCannotReceiveAnUpdate() throws {
        _ = try scan(scope)
        let state = try env.stateDir
        let original = try Data(contentsOf: URL(fileURLWithPath: store))
        try Data([1]).write(to: URL(fileURLWithPath: scope + "/file"))
        defer { chmod(state, 0o700) }
        XCTAssertThrowsError(try StorageChanges(env: env).scan(scope: scope, exclusions: ScanExclusions(paths: [])) { walker in
            let report = walker.scan(scope: scope)
            XCTAssertEqual(chmod(state, 0o777), 0)
            return report
        })
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: store)), original)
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
        let first = try scan(scope)
        XCTAssertTrue(first.json.contains("\"baseline_missing\":true"))
        XCTAssertNil(first.groups[0].deltaBytes)
        let path = scope + "/personal\t雪\n"
        try Data(repeating: 42, count: 7).write(to: URL(fileURLWithPath: path))
        var info = stat()
        XCTAssertEqual(lstat(path, &info), 0)
        let bytes = info.st_blocks * 512
        XCTAssertGreaterThan(bytes, 7)
        let growth = try scan(scope)
        XCTAssertEqual(growth.groups[0].deltaBytes, bytes)
        XCTAssertFalse(growth.groups[0].baselineMissing)
        XCTAssertEqual(try scan(scope).groups[0].deltaBytes, 0)
        try files.removeItem(atPath: path)
        XCTAssertTrue(try scan(scope).json.contains("\"delta_bytes\":-\(bytes)"))
        XCTAssertFalse(files.fileExists(atPath: try env.history))
        XCTAssertFalse(try String(contentsOfFile: store, encoding: .utf8).contains("personal"))
    }

    func testScopeExclusionsAndGroupScopeAreIndependentAndPrivate() throws {
        let first = scope + "/private\nfolder", second = scope + "/secret"
        for path in [first, second] { try files.createDirectory(atPath: path, withIntermediateDirectories: false) }
        let report = sample(10, group: "old_downloads")
        XCTAssertTrue(try record(report, excluding: [first, second]).groups[0].baselineMissing)
        XCTAssertTrue(try record(report, excluding: [first]).groups[0].baselineMissing)
        let different = sample(10, group: "old_downloads", in: home)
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

    func testDeniedSubtreeCannotAdvanceAnyComparison() throws {
        try XCTSkipIf(geteuid() == 0, "root can read the denied directory")
        let blocked = home + "/Library/Caches/Busy"
        try files.createDirectory(atPath: blocked, withIntermediateDirectories: true)
        func measureHome() throws -> StorageReport {
            try StorageChanges(env: env).scan(scope: home, exclusions: ScanExclusions(paths: [])) {
                $0.scan(scope: home, home: home)
            }
        }
        let first = try measureHome()
        let baseline = try Data(contentsOf: URL(fileURLWithPath: store))
        try Data(repeating: 1, count: 8192).write(to: URL(fileURLWithPath: scope + "/new"))
        XCTAssertEqual(chmod(blocked, 0), 0)
        defer { chmod(blocked, 0o700) }
        let partial = try measureHome()
        XCTAssertTrue(partial.incomplete)
        XCTAssertTrue(partial.groups.allSatisfy { $0.deltaBytes == nil && !$0.baselineMissing })
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: store)), baseline)
        XCTAssertEqual(chmod(blocked, 0o700), 0)
        let restored = try measureHome()
        XCTAssertFalse(restored.incomplete)
        XCTAssertEqual(restored.groups[0].deltaBytes, restored.groups[0].allocatedBytes - first.groups[0].allocatedBytes)
    }

    func testNoSampleForExcludedRootOrPartialOrFailedScan() throws {
        let exclusions = try ScanExclusions(paths: [home])
        let excluded = StorageWalker(exclusions: exclusions).scan(scope: scope)
        XCTAssertFalse(excluded.incomplete)
        XCTAssertEqual(try scan(scope, excluding: [home]).json, excluded.json)
        let failed = try StorageWalker(exclusions: ScanExclusions(paths: [])).scan(scope: scope + "/missing")
        XCTAssertTrue(failed.incomplete)
        XCTAssertEqual(try record(failed).json, failed.json)
        XCTAssertFalse(files.fileExists(atPath: try env.stateDir))
        _ = try record(sample(50))
        var partial = sample(0)
        partial.groups.append(StorageGroup(group: "archives", scope: scope, incomplete: true))
        XCTAssertEqual(try record(partial).groups.map(\.json), partial.groups.map(\.json))
        partial.groups.removeLast()
        partial.incomplete = true
        XCTAssertEqual(try record(partial).groups.map(\.json), partial.groups.map(\.json))
        XCTAssertEqual(try record(sample(55)).groups[0].deltaBytes, 5)
    }

    func testOnlyStableLabelsAndNoLegacyHistoryMigration() throws {
        try files.createDirectory(atPath: env.stateDir, withIntermediateDirectories: true)
        let old = Data("2020-01-01 10:00,clean,123,999,73,0,0,0,0,5,0\n".utf8)
        let history = try URL(fileURLWithPath: env.history)
        try old.write(to: history)
        let unknown = sample(200, group: "renamed/" + scope)
        XCTAssertEqual(try record(unknown).groups[0].json, unknown.groups[0].json)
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
        try files.createDirectory(atPath: env.stateDir, withIntermediateDirectories: true)
        let url = try URL(fileURLWithPath: store)
        let input = Data("scan-st_blocks-512-v1\0\(scope)\0children\(scope)\0".utf8)
        let key = Data(SHA256.hash(data: input)).base64EncodedString()
        let old = #"[{"bytes":500,"key":"\#(key)"}]"#
        try Data(old.utf8).write(to: url)
        XCTAssertEqual(chmod(try store, 0o600), 0)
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
