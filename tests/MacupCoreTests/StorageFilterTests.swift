import Darwin
import XCTest
@testable import MacupCore

final class StorageFilterTests: XCTestCase {
    private let home = "/private/tmp/filters-" + UUID().uuidString
    private var downloads: String { home + "/Downloads" }
    private let now: Int64 = 1_700_000_000
    private var cutoff: Int64 { now - 91 * 86_400 }
    private let gib: Int64 = 1 << 30
    private let files = FileManager.default

    override func setUpWithError() throws {
        try files.createDirectory(atPath: downloads, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try files.removeItem(atPath: home)
    }

    private func scan(_ scope: String, excluding paths: [String] = []) throws -> StorageReport {
        let walker = StorageWalker(exclusions: try ScanExclusions(paths: paths))
        return walker.scan(scope: scope, home: home, now: now)
    }

    private func modify(_ path: String, at seconds: Int64) throws {
        try files.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(seconds))], ofItemAtPath: path)
    }

    @discardableResult
    private func file(_ path: String, bytes: Int64 = 7) throws -> String {
        try files.createDirectory(atPath: Measure.parent(path), withIntermediateDirectories: true)
        try Data("example".utf8).write(to: URL(fileURLWithPath: path))
        XCTAssertEqual(truncate(path, bytes), 0)
        return path
    }

    private func allocated(_ paths: [String]) -> Int64 {
        paths.reduce(0) { total, path in
            var info = stat()
            XCTAssertEqual(lstat(path, &info), 0)
            return total + info.st_blocks * 512
        }
    }

    func testBoundariesAndReadOnlyDiscovery() throws {
        let exact = try file(downloads + "/exact", bytes: gib)
        let large = try file(downloads + "/雪 \t\n.DmG", bytes: gib + 1)
        let archive = try file(downloads + "/nested/data.tar.GZ")
        let installer = try file(downloads + "/nested/.setup.PKG")
        try file(downloads + "/image.dmg.part")
        try modify(exact, at: cutoff + 1)
        try modify(large, at: cutoff)
        try modify(archive, at: cutoff - 1)
        let report = try scan(downloads)
        XCTAssertFalse(report.incomplete)
        XCTAssertEqual(report.groups.map(\.group), ["children", "large_files", "old_downloads", "installers", "archives"])
        XCTAssertEqual(report.groups[1].items.map(\.path), [large])
        XCTAssertEqual(report.groups[2].items.map(\.path), [large])
        XCTAssertEqual(report.groups[2].items.first?.modified, cutoff)
        XCTAssertEqual(Set(report.groups[3].items.map(\.path)), [large, installer])
        XCTAssertEqual(report.groups[4].items.map(\.path), [archive])
        XCTAssertEqual(report.matchedLogicalBytes, gib + 15)
        XCTAssertEqual(report.matchedAllocatedBytes, allocated([large, installer, archive]))
        XCTAssertEqual(try files.contentsOfDirectory(atPath: home), ["Downloads"])
        XCTAssertEqual(try String(contentsOfFile: installer, encoding: .utf8), "example")
        XCTAssertFalse(report.json.contains("token"))
        XCTAssertFalse(report.json.contains("pick"))
        XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(report.json.utf8)))
    }

    func testOldDirectoriesAndLinksContributeOncePerGroupAndOnceToUnion() throws {
        let outside = try file(home + "/plain")
        let old = downloads + "/old"
        let loose = try file(old + "/nested/data")
        let archive = try file(old + "/nested/archive.ZIP")
        let other = downloads + "/other"
        let second = try file(other + "/second")
        let package = downloads + "/fresh/installer.pkg"
        try files.createDirectory(atPath: Measure.parent(package), withIntermediateDirectories: false)
        for path in [old + "/linked", other + "/linked", package, downloads + "/copy.zip"] {
            XCTAssertEqual(link(outside, path), 0)
        }
        try modify(old, at: cutoff)
        try modify(other, at: cutoff)
        let oldAllocation = allocated([old, old + "/nested", loose, archive, other, second, outside])
        for scope in [home, downloads] {
            let report = try scan(scope)
            XCTAssertFalse(report.incomplete)
            XCTAssertEqual(report.groups[0].logicalBytes, 28)
            XCTAssertEqual(Set(report.groups[2].items.map(\.path)), [old, other])
            XCTAssertEqual(report.groups[2].logicalBytes, 28)
            XCTAssertEqual(report.groups[2].allocatedBytes, oldAllocation)
            XCTAssertEqual(report.groups[3].items.map(\.path), [package])
            XCTAssertEqual(report.groups[4].logicalBytes, 14)
            XCTAssertEqual(report.matchedLogicalBytes, 28)
            XCTAssertEqual(report.matchedAllocatedBytes, oldAllocation)
        }
    }

    func testEveryMatchingLinkNameGetsAChanceRegardlessOfEnumerationOrder() throws {
        let plain = try file(home + "/plain", bytes: gib + 2)
        let installer = downloads + "/install.dmg"
        let zip = downloads + "/items.zip"
        for path in [installer, zip, downloads + "/items.7z", downloads + "/plain"] {
            XCTAssertEqual(link(plain, path), 0)
        }
        try modify(plain, at: cutoff)
        let report = try scan(home)
        for group in report.groups {
            XCTAssertEqual(group.logicalBytes, gib + 2)
            XCTAssertEqual(group.allocatedBytes, allocated([plain]) + (group.group == "children" ? allocated([downloads]) : 0))
        }
        XCTAssertEqual(report.groups[2].items.count, 1)
        XCTAssertEqual(report.groups[3].items.map(\.path), [installer])
        XCTAssertEqual(report.groups[4].items.count, 1)
        XCTAssertEqual(report.matchedLogicalBytes, gib + 2)
        XCTAssertEqual(report.matchedAllocatedBytes, allocated([plain]))
    }

    func testUnrelatedRootsExclusionsAndIncompleteScans() throws {
        let scope = home + "/other/Downloads"
        let archive = try file(scope + "/only.rar")
        try modify(archive, at: cutoff)
        try file(scope + "/private/hidden.pkg")
        try file(scope + "/Example.app/Contents/hidden.dmg")
        try file(scope + "/.remote.zip.icloud")
        XCTAssertEqual(symlink(archive, scope + "/alias.pkg"), 0)
        let report = try scan(scope, excluding: [scope + "/private"])
        XCTAssertFalse(report.incomplete)
        XCTAssertTrue(report.groups[2].items.isEmpty)
        XCTAssertTrue(report.groups[3].items.isEmpty)
        XCTAssertEqual(report.groups[4].items.map(\.path), [archive])
        XCTAssertEqual(report.matchedLogicalBytes, 7)
        let excluded = try scan(scope, excluding: [scope])
        XCTAssertFalse(excluded.incomplete)
        XCTAssertEqual(excluded.matchedAllocatedBytes, 0)
        XCTAssertTrue(excluded.groups.allSatisfy { $0.items.isEmpty })
        let missing = try scan(home + "/missing")
        XCTAssertTrue(missing.incomplete)
        XCTAssertTrue(missing.groups.allSatisfy(\.incomplete))
    }

    func testTotalsIncludeMatchesBeyondBothCaps() throws {
        for index in 0..<112 {
            try file(downloads + "/\(index).zip")
        }
        let report = try scan(downloads)
        for group in [report.groups[0], report.groups[4]] {
            XCTAssertTrue(group.truncated)
            XCTAssertEqual(group.items.count, 100)
            XCTAssertEqual(group.logicalBytes, 112 * 7)
            XCTAssertEqual(group.items.map(\.path), Array((0..<112).map { downloads + "/\($0).zip" }.sorted().prefix(100)))
        }
        XCTAssertEqual(report.matchedLogicalBytes, 112 * 7)
        XCTAssertEqual(report.matchedAllocatedBytes, report.groups[0].allocatedBytes)
    }

    func testPhysicalDownloadsSpellingAndTrailingSeparator() throws {
        let actual = home + "/downloads"
        XCTAssertEqual(rename(downloads, actual), 0)
        let path = try file(actual + "/old")
        try modify(path, at: cutoff)
        let isDownloads = files.fileExists(atPath: downloads)
        for scope in [home, actual, actual + "/"] {
            let report = try scan(scope)
            XCTAssertFalse(report.incomplete)
            XCTAssertEqual(report.groups[2].items.map(\.path), isDownloads ? [path] : [])
        }
    }

    func testReviewDeduplicatesOnlyIdenticalNormalizedExclusionBytes() throws {
        let selected = try file(downloads + "/copy")
        let excluded = downloads + "/café", alternate = downloads + "/cafe\u{301}"
        try files.createDirectory(atPath: excluded, withIntermediateDirectories: false)
        if !files.fileExists(atPath: alternate) {
            try files.createDirectory(atPath: alternate, withIntermediateDirectories: false)
        }
        try files.createDirectory(atPath: home + "/.Trash", withIntermediateDirectories: false)
        let service = ReviewedTrash(env: try Env(["HOME": home]))
        let repeated = Array(repeating: excluded + "/.", count: 1_200)
        let exclusions = try ScanExclusions(paths: repeated + [excluded + "//", alternate])
        let expected = try service.review(scope: downloads, path: selected, exclusions: [excluded, alternate])
        let selection = try service.reviewFiles(scope: downloads, paths: [selected], exclusions: exclusions)[0]
        XCTAssertEqual(selection.token.utf8.count, expected.token.utf8.count)
        XCTAssertEqual(service.consume(selection.token).result, "trashed")
        XCTAssertEqual(try String(contentsOfFile: home + "/.Trash/copy", encoding: .utf8), "example")
    }

    func testReviewRefusesOversizedTokenWithoutDroppingDistinctExclusions() throws {
        let selected = try file(downloads + "/copy")
        try files.createDirectory(atPath: home + "/.Trash", withIntermediateDirectories: false)
        let service = ReviewedTrash(env: try Env(["HOME": home]))
        let directories = (0..<1_200).map { downloads + "/private-\($0)" }
        for directory in directories { try files.createDirectory(atPath: directory, withIntermediateDirectories: false) }
        let exclusions = try ScanExclusions(paths: directories)
        XCTAssertThrowsError(try service.reviewFiles(scope: downloads, paths: [selected], exclusions: exclusions)) { error in
            XCTAssertEqual((error as? ReviewedTrash.Failure)?.rawValue, "token_too_large")
        }
        XCTAssertTrue(files.fileExists(atPath: selected))
        XCTAssertEqual(try files.contentsOfDirectory(atPath: home + "/.Trash"), [])
    }

    func testReviewCarriesValidatedExclusionsThroughConsumption() throws {
        let selected = try file(downloads + "/copy")
        let excluded = downloads + "/private"
        try files.createDirectory(atPath: excluded, withIntermediateDirectories: false)
        try files.createDirectory(atPath: home + "/.Trash", withIntermediateDirectories: false)
        let service = ReviewedTrash(env: try Env(["HOME": home]))
        try files.createDirectory(atPath: excluded + "2", withIntermediateDirectories: false)
        let exclusions = try ScanExclusions(paths: [excluded + "2", excluded + "/.", excluded + "//"])
        let selections = try service.reviewFiles(scope: downloads, paths: [selected], exclusions: exclusions)
        try files.moveItem(atPath: excluded, toPath: excluded + ".saved")
        try files.createDirectory(atPath: excluded, withIntermediateDirectories: false)
        XCTAssertEqual(service.consume(try XCTUnwrap(selections.first).token).result, "refused")
        XCTAssertTrue(files.fileExists(atPath: selected))
    }
}

extension StorageFilterTests {
    func testPersonalReviewRefusesPackagesAndPlaceholdersEvenAboveScope() throws {
        let service = ReviewedTrash(env: try Env(["HOME": home]))
        try files.createDirectory(atPath: home + "/.Trash", withIntermediateDirectories: false)
        let exclusions = try ScanExclusions(paths: [])
        for relative in ["Example.app/Contents/MacOS/Example", ".file.icloud/child", "remote.icloud", "other.ICLOUD"] {
            let path = try file(downloads + "/" + relative)
            XCTAssertThrowsError(try service.reviewFiles(scope: downloads, paths: [path], exclusions: exclusions), relative)
            XCTAssertThrowsError(try service.review(scope: Measure.parent(path), path: path), relative)
        }
    }

    func testPersonalReviewRequiresTheStoredSpellingOfEveryAncestor() throws {
        let service = ReviewedTrash(env: try Env(["HOME": home]))
        try files.createDirectory(atPath: home + "/.Trash", withIntermediateDirectories: false)
        let exclusions = try ScanExclusions(paths: [])
        let path = try file(downloads + "/some.zip")
        let alias = home + "/downloads/some.zip"
        try file(downloads + "/.file.icloud/child")
        XCTAssertEqual(mkdir(downloads + "/café", 0o700), 0)
        let exact = try file(downloads + "/café/nested/child")
        for paths in [[path, alias], [alias], [downloads + "/.file.ICLOUD/child"], [downloads + "/cafe\u{301}/nested/child"]] {
            XCTAssertThrowsError(try service.reviewFiles(scope: home, paths: paths, exclusions: exclusions), paths.description)
        }
        let selections = try service.reviewFiles(scope: home, paths: [path, exact], exclusions: exclusions)
        XCTAssertEqual(selections.map(\.path), [path, exact])
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(selections[0]))
        XCTAssertEqual(encoded as? [String: String], ["path": path, "token": selections[0].token])
        XCTAssertEqual(rename(downloads, home + "/downloads"), 0)
        XCTAssertEqual(service.consume(selections[0].token).result, "refused")
        XCTAssertEqual(try String(contentsOfFile: alias, encoding: .utf8), "example")
        XCTAssertEqual(try files.contentsOfDirectory(atPath: home + "/.Trash"), [])
    }

    func testFinderPackageFlagIsRecheckedBeforeConsumingPersonalFiles() throws {
        let service = ReviewedTrash(env: try Env(["HOME": home]))
        try files.createDirectory(atPath: home + "/.Trash", withIntermediateDirectories: false)
        let path = try file(downloads + "/folder/file")
        let exclusions = try ScanExclusions(paths: [])
        let selection = try service.reviewFiles(scope: downloads, paths: [path], exclusions: exclusions)[0]
        var finder = [UInt8](repeating: 0, count: 32)
        finder[8] = 0x20
        XCTAssertEqual(setxattr(downloads, "com.apple.FinderInfo", finder, finder.count, 0, 0), 0)
        XCTAssertThrowsError(try service.review(scope: Measure.parent(path), path: path))
        XCTAssertEqual(service.consume(selection.token).result, "refused")
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "example")
        XCTAssertEqual(try files.contentsOfDirectory(atPath: home + "/.Trash"), [])
    }

    func testReviewRequiresExplicitUniqueFilesInsideScopeBeforeIssuingTokens() throws {
        let path = try file(downloads + "/plain")
        let privateFile = try file(downloads + "/private/secret")
        let outside = try file(home + "/Downloads2/outside")
        let service = ReviewedTrash(env: try Env(["HOME": home]))
        try files.createDirectory(atPath: home + "/.Trash", withIntermediateDirectories: false)
        let exclusions = try ScanExclusions(paths: [downloads + "/private"])
        for paths in [[], [path, path], [path, outside], [path, "relative"], [path, privateFile], [downloads + "/../plain"]] {
            XCTAssertThrowsError(try service.reviewFiles(scope: downloads, paths: paths, exclusions: exclusions))
            XCTAssertFalse(files.fileExists(atPath: service.env.stateDir))
        }
        let alias = downloads + "/alias"
        XCTAssertEqual(symlink(path, alias), 0)
        let linkName = downloads + "/hard"
        XCTAssertEqual(link(path, linkName), 0)
        for unsupported in [path, alias, downloads + "/private", try file(downloads + "/remote.icloud")] {
            XCTAssertThrowsError(try service.reviewFiles(scope: downloads, paths: [unsupported], exclusions: exclusions))
        }
        XCTAssertEqual(try files.contentsOfDirectory(atPath: home + "/.Trash"), [])
        XCTAssertTrue(files.fileExists(atPath: path))
    }

    func testExplicitDuplicateMemberReviewRevalidatesAndSupportsRestore() throws {
        let first = try file(downloads + "/plain")
        let selected = try file(downloads + "/copy \t\n")
        let changed = try file(downloads + "/another")
        let service = ReviewedTrash(env: try Env(["HOME": home]))
        try files.createDirectory(atPath: home + "/.Trash", withIntermediateDirectories: false)
        let exclusions = try ScanExclusions(paths: [])
        let selections = try service.reviewFiles(scope: downloads, paths: [selected, changed], exclusions: exclusions)
        XCTAssertEqual(selections.map(\.path), [selected, changed])
        XCTAssertEqual(try files.contentsOfDirectory(atPath: home + "/.Trash"), [])
        try files.moveItem(atPath: changed, toPath: changed + ".saved")
        try file(changed)
        XCTAssertEqual(service.consume(selections[1].token).result, "refused")
        let outcome = service.consume(selections[0].token)
        XCTAssertEqual(outcome.result, "trashed")
        try files.moveItem(atPath: XCTUnwrap(outcome.destination), toPath: selected)
        for path in [first, selected, changed, changed + ".saved"] {
            XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "example")
        }
    }
}
