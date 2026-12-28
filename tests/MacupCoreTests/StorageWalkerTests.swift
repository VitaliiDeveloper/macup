import Darwin
import XCTest
@testable import MacupCore

final class StorageWalkerTests: XCTestCase {
    let files = FileManager.default
    let root = "/private/tmp/walker-" + UUID().uuidString

    override func setUpWithError() throws {
        try files.createDirectory(atPath: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try files.removeItem(atPath: root)
    }

    private func walker(excluding paths: [String] = [], seconds: Int = 0) throws -> StorageWalker {
        StorageWalker(exclusions: try ScanExclusions(paths: paths), seconds: seconds)
    }

    private func directory(_ name: String) throws {
        try files.createDirectory(atPath: root + "/" + name, withIntermediateDirectories: true)
    }

    @discardableResult
    private func file(_ name: String, size: Int = 7) throws -> stat {
        let path = root + "/" + name
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { throw POSIXError(.EIO) }
        defer { close(descriptor) }
        let contents = [UInt8](repeating: 42, count: size)
        XCTAssertEqual(write(descriptor, contents, size), size)
        var info = stat()
        XCTAssertEqual(fstat(descriptor, &info), 0)
        return info
    }

    func testReplacementOfExcludedAncestorKeepsOriginalPathPrivate() throws {
        try directory("parent/private")
        let excluded = root + "/parent/private"
        let scanner = try walker(excluding: [excluded + "/."])
        try files.moveItem(atPath: root + "/parent", toPath: root + "/renamed")
        try directory("parent/private")
        try file("parent/private/secret")
        XCTAssertTrue(scanner.exclusions.excludes(excluded + "/secret"))
        XCTAssertEqual(scanner.walk(scope: excluded) { _, _, _ in XCTFail("Excluded entry") }, .excluded)
        let report = scanner.scan(scope: root)
        XCTAssertFalse(report.incomplete)
        XCTAssertEqual(report.groups.first?.logicalBytes, 0)
    }

    func testPhysicalNamesSizesAndHardLinks() throws {
        let folder = " \t雪\n "
        try directory(folder)
        let name = folder + "/\u{301}é\t\n"
        let first = try file(name)
        let second = try file("a")
        XCTAssertEqual(link(root + "/a", root + "/hard link"), 0)
        XCTAssertEqual(symlink(root + "/a", root + "/alias"), 0)
        XCTAssertEqual(mkfifo(root + "/pipe", 0o600), 0)
        let sparse = root + "/sparse"
        try file("sparse")
        XCTAssertEqual(truncate(sparse, 1 << 31), 0)
        var sparseInfo = stat(), folderInfo = stat()
        XCTAssertEqual(lstat(sparse, &sparseInfo), 0)
        XCTAssertEqual(lstat(root + "/" + folder, &folderInfo), 0)
        var paths = [[UInt8]]()
        let report = try walker().scan(scope: root + "/") { item, info, depth in
            paths.append(Array(item.path.utf8))
            XCTAssertEqual(item.modified, Int64(info.st_mtimespec.tv_sec))
            XCTAssertEqual(depth, info.st_ino == first.st_ino ? 2 : 1)
        }
        let children = try XCTUnwrap(report.groups.first)
        XCTAssertFalse(report.incomplete)
        XCTAssertEqual(children.group, "children")
        XCTAssertFalse(children.truncated)
        XCTAssertEqual(children.items.count, 3)
        XCTAssertEqual(paths.count, 4)
        XCTAssertTrue(paths.contains(Array((root + "/" + name).utf8)))
        XCTAssertEqual(children.logicalBytes, 14 + sparseInfo.st_size)
        XCTAssertEqual(children.allocatedBytes, (first.st_blocks + second.st_blocks + sparseInfo.st_blocks + folderInfo.st_blocks) * 512)
        XCTAssertEqual(children.items.first { $0.path == root + "/" + folder }?.logicalBytes, 7)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: root + "/a")), Data(repeating: 42, count: 7))
        XCTAssertFalse(report.json.contains("pick"))
    }

    func testPrunesBeforeEnumerationAndAggregation() throws {
        try directory("folder/private/child")
        try directory("folder/private2")
        try directory("folder/Example.app/Contents")
        try directory("folder/.Folder.icloud/nested")
        for path in ["private/child/secret", "private2/visible", "Example.app/Contents/hidden", ".document.icloud",
                     "download.icloud", ".Folder.icloud/nested/hidden"] {
            try file("folder/" + path)
        }
        let excluded = root + "/folder/private"
        XCTAssertEqual(symlink(excluded, root + "/folder/link"), 0)
        let scan = try walker(excluding: [excluded, excluded])
        var seen = [String]()
        let result = scan.scan(scope: root) { item, _, _ in seen.append(item.path) }
        XCTAssertFalse(result.incomplete)
        XCTAssertEqual(seen, [root + "/folder/private2/visible", root + "/folder/private2", root + "/folder"])
        XCTAssertEqual(result.groups.first?.logicalBytes, 7)
        let text = result.text(I18n(lang: .en, translations: [:]))
        XCTAssertTrue(text.contains("Skipped packages"))
        XCTAssertTrue(text.contains("Skipped cloud"))
        XCTAssertFalse(text.contains("Example.app"))
        XCTAssertFalse(text.contains(".document.icloud"))
        for scope in [excluded, excluded + "/child"] {
            XCTAssertEqual(scan.walk(scope: scope) { _, _, _ in XCTFail() }, .excluded)
            let report = scan.scan(scope: scope)
            XCTAssertFalse(report.incomplete)
            XCTAssertEqual(report.groups.first?.items.count, 0)
            XCTAssertFalse(report.json.contains("skipped_"))
        }
        for (relative, flag) in [("Example.app", "skipped_packages"), ("Example.app/Contents", "skipped_packages"),
                                 (".Folder.icloud", "skipped_cloud_items")] {
            let report = scan.scan(scope: root + "/folder/" + relative)
            XCTAssertTrue(report.incomplete)
            XCTAssertTrue(report.json.contains("\"\(flag)\":true"))
        }
    }

    func testVolumeAndDatalessMetadata() {
        var metadata = stat()
        metadata.st_dev = 17
        XCTAssertTrue(StorageWalker.available("file", metadata, on: 17))
        XCTAssertFalse(StorageWalker.available("file", metadata, on: 18))
        metadata.st_flags = UInt32(SF_DATALESS)
        XCTAssertFalse(StorageWalker.available("remote", metadata, on: 17))
    }

    func testExcludedNameAndRenamedDirectoryBothStayPruned() throws {
        try directory("private")
        try file("private/original")
        let excluded = root + "/private"
        let alias = files.fileExists(atPath: root + "/PRIVATE") ? root + "/PRIVATE" : excluded
        let scan = try walker(excluding: [alias + "/./"])
        XCTAssertEqual(rename(excluded, root + "/renamed"), 0)
        try directory("private/nested")
        try file("private/nested/secret")
        try file("private2")
        var seen = [String]()
        let report = scan.scan(scope: root) { item, _, _ in seen.append(item.path) }
        XCTAssertFalse(report.incomplete)
        XCTAssertEqual(seen, [root + "/private2"])
        XCTAssertEqual(report.groups.first?.logicalBytes, 7)
        for scope in [excluded, excluded + "/nested", root + "/renamed"] {
            XCTAssertEqual(scan.walk(scope: scope) { _, _, _ in XCTFail() }, .excluded)
        }
    }

    func testFinderPackageWithoutExtensionIsPruned() throws {
        try directory("package")
        try file("package/secret")
        var finderInfo = [UInt8](repeating: 0, count: 32)
        finderInfo[8] = 0x20
        let package = root + "/package"
        XCTAssertEqual(setxattr(package, "com.apple.FinderInfo", finderInfo, finderInfo.count, 0, 0), 0)
        let scan = try walker()
        let status = scan.walk(scope: root, directory: { _, _ in
            XCTFail("Package reached the directory callback")
            return .descend
        }) { _, _, _ in XCTFail("Package contents escaped") }
        XCTAssertEqual(status, .complete)
        XCTAssertTrue(scan.scan(scope: package).incomplete)
    }

    func testInventoryRootDistinguishesAbsenceFromForeignOwnership() throws {
        try directory("data")
        try file("data/content")
        var scanner = try walker()
        let homeDepth = root.split(separator: "/").count
        scanner.inventory = .init(homeDepth: homeDepth, owner: geteuid(), countHardLink: { _ in true },
                                  includePackage: { _ in false })
        XCTAssertEqual(scanner.walk(scope: root + "/missing/data") { _, _, _ in XCTFail() }, .missing)

        var reasons = Set<StorageReport.Skip>()
        scanner.inventory = .init(homeDepth: homeDepth, owner: geteuid() &+ 1, countHardLink: { _ in true },
                                  includePackage: { _ in false })
        let foreign = scanner.walk(scope: root + "/data", skipped: { reasons.insert($0) }) { _, _, _ in XCTFail() }
        XCTAssertEqual(foreign, .unavailable)
        XCTAssertEqual(reasons, [.foreignOwners])
    }

    func testInvalidAndUnreadableRootsWithActiveExclusions() throws {
        try directory("excluded")
        try directory("physical/inside")
        try file("regular")
        XCTAssertEqual(symlink(root + "/physical", root + "/alias"), 0)
        let scan = try walker(excluding: [root + "/excluded"])
        XCTAssertEqual(scan.walk(scope: root + "/physical/inside") { _, _, _ in XCTFail() }, .complete)
        let english = I18n(lang: .en, translations: [:])
        let unavailable = "Folder not found or not accessible."
        for path in ["", "relative", root + "/regular", root + "/missing/child", root + "/alias/inside",
                     root + "/excluded/../physical", root + "\0suffix", root + "/PHYSICAL/inside"] {
            let report = scan.scan(scope: path)
            XCTAssertTrue(report.incomplete, path)
            XCTAssertEqual(report.groups.first?.incomplete, true)
            XCTAssertEqual(report.groups.first?.items.count, 0)
            XCTAssertTrue(report.text(english).contains(unavailable))
            XCTAssertFalse(report.text(english).contains("Immediate contents"))
        }
        guard geteuid() != 0 else { throw XCTSkip("Permission tests require a non-root account") }
        let denied = root + "/physical"
        XCTAssertEqual(chmod(denied, 0), 0)
        defer { XCTAssertEqual(chmod(denied, 0o700), 0) }
        let deniedRoot = scan.scan(scope: denied)
        XCTAssertTrue(deniedRoot.incomplete)
        XCTAssertTrue(deniedRoot.text(english).contains(unavailable))
        let partial = scan.scan(scope: root)
        XCTAssertTrue(partial.incomplete)
        XCTAssertFalse(partial.text(english).contains(unavailable))
        XCTAssertTrue(partial.text(english).contains("regular"))
    }

    func testRankedCapDoesNotLimitVisitorsOrTotals() throws {
        var allocated: Int64 = 0
        for index in 0..<1200 {
            allocated += try file("item-\(index)").st_blocks * 512
        }
        let large = try file("winner", size: 131072)
        var visited = 0
        let report = try walker().scan(scope: root) { _, _, _ in visited += 1 }
        let children = try XCTUnwrap(report.groups.first)
        XCTAssertFalse(report.incomplete)
        XCTAssertTrue(children.truncated)
        XCTAssertEqual(visited, 1201)
        XCTAssertEqual(children.items.count, 100)
        XCTAssertEqual(children.logicalBytes, 1200 * 7 + large.st_size)
        XCTAssertEqual(children.allocatedBytes, allocated + large.st_blocks * 512)
        XCTAssertEqual(children.items.first?.path, root + "/winner")
        let expected = (0..<1200).map { root + "/item-\($0)" }.sorted()
        XCTAssertEqual(children.items.dropFirst().map(\.path), Array(expected.prefix(99)))
    }

    func testPrunedProjectStillMeasuresItsDescendants() throws {
        try directory("project/.build/nested/.build")
        try directory("skip")
        try file("project/.build/nested/.build/output")
        try file("skip/hidden")
        var visited = [StorageItem]()
        let status = try walker().walk(scope: root, directory: { path, depth in
            if path.hasSuffix("/skip") { return .skip }
            if depth == 2 { return .measure }
            XCTAssertEqual(depth, 1)
            return .descend
        }) { item, _, _ in visited.append(item) }
        XCTAssertEqual(status, .complete)
        XCTAssertEqual(visited.map(\.path), [root + "/project/.build", root + "/project"])
        XCTAssertEqual(visited.map(\.logicalBytes), [7, 7])
    }

    func testTiesUseBytesAndTotalsRefuseOverflow() {
        var group = StorageGroup(group: "children", scope: root)
        for name in ["é", "e\u{301}"] {
            group.include(StorageItem(path: root + "/" + name, logicalBytes: 1, allocatedBytes: 0, modified: 0), limit: 1)
        }
        XCTAssertEqual(group.items.first.map { Array($0.path.utf8) }, Array((root + "/e\u{301}").utf8))
        XCTAssertTrue(group.truncated)
        XCTAssertEqual(group.logicalBytes, 2)
        group.include(StorageItem(path: root + "/huge", logicalBytes: .max, allocatedBytes: 0, modified: 0), limit: 1)
        XCTAssertTrue(group.incomplete)
        XCTAssertEqual(group.logicalBytes, 2)
    }

    func testFileDisappearsDuringEnumeration() throws {
        try file("temporary")
        try files.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: root)
        let report = try walker().scan(scope: root) { item, _, _ in
            XCTAssertEqual(unlink(item.path), 0)
        }
        XCTAssertTrue(report.incomplete)
        XCTAssertTrue(try XCTUnwrap(report.groups.first).incomplete)
        XCTAssertFalse(report.rootUnavailable)
    }

    func testReplacedRootDoesNotLookMissing() throws {
        try directory("scope")
        let scope = root + "/scope"
        var scanner = try walker()
        scanner.expectedRoot = try ReviewedTrash.Stamp(ReviewedTrash.Directory(scope).info)
        try files.moveItem(atPath: scope, toPath: root + "/previous")
        try directory("scope")
        let report = scanner.scan(scope: scope)
        XCTAssertTrue(report.incomplete)
        XCTAssertFalse(report.rootUnavailable)
    }

    func testDisappearanceAndReplacementBeforeOpen() throws {
        for replacement in ["gone", "symlink", "excluded"] {
            try directory("candidate")
            try directory("excluded")
            try file("excluded/secret")
            let candidate = root + "/candidate", excluded = root + "/excluded"
            let status = try walker(excluding: [excluded]).walk(scope: root, directory: { path, _ in
                XCTAssertEqual(path, candidate)
                XCTAssertEqual(rmdir(candidate), 0)
                if replacement == "symlink" { XCTAssertEqual(symlink(excluded, candidate), 0) }
                if replacement == "excluded" { XCTAssertEqual(rename(excluded, candidate), 0) }
                return .descend
            }) { _, _, _ in XCTFail("Replacement escaped validation") }
            XCTAssertEqual(status, .incomplete)
            for path in try files.contentsOfDirectory(atPath: root) { try files.removeItem(atPath: root + "/" + path) }
        }
    }

    func testMoveIntoExclusionStopsBufferedEntriesAndNewFiles() throws {
        try directory("exclude")
        let excluded = root + "/exclude"
        for count in [2, 2000] {
            let folder = "scan-\(count)"
            let scope = root + "/" + folder
            let moved = excluded + "/" + folder
            try directory(folder)
            for index in 0..<count { try file(folder + "/regular-\(index)") }
            var seen = [String]()
            let report = try walker(excluding: [excluded]).scan(scope: scope) { item, _, _ in
                seen.append(item.path)
                guard seen.count == 1 else { return }
                XCTAssertEqual(rename(scope, moved), 0)
                if count == 2 {
                    let other = item.path.hasSuffix("-0") ? "regular-1" : "regular-0"
                    XCTAssertEqual(truncate(moved + "/" + other, 65_536), 0)
                    XCTAssertEqual(symlink(moved, scope), 0)
                } else {
                    do { try file("exclude/" + folder + "/secret-zzz", size: 65_536) }
                    catch { XCTFail("Could not create fixture: \(error)") }
                }
            }
            XCTAssertTrue(report.incomplete)
            XCTAssertTrue(try XCTUnwrap(report.groups.first).incomplete)
            XCTAssertEqual(seen.count, 1)
            XCTAssertFalse(seen.contains(scope + "/secret-zzz"))
            XCTAssertEqual(report.groups.first?.logicalBytes, 7)
        }
    }

    func testMoveDuringDirectoryDecisionStopsDescent() throws {
        try directory("exclude")
        try directory("scan/child")
        try file("scan/child/secret")
        let scope = root + "/scan", excluded = root + "/exclude"
        let scan = try walker(excluding: [excluded])
        for action in [StorageWalker.Descent.skip, .descend, .measure] {
            let status = scan.walk(scope: scope, directory: { path, _ in
                XCTAssertEqual(path, scope + "/child")
                XCTAssertEqual(rename(scope, excluded + "/moved"), 0)
                return action
            }) { _, _, _ in XCTFail("Visited a moved subtree") }
            XCTAssertEqual(status, .incomplete)
            XCTAssertEqual(rename(excluded + "/moved", scope), 0)
        }
    }

    func testMoveDuringRecursionSuppressesStaleDirectoryTotals() throws {
        try directory("exclude")
        try directory("scan/child/nested")
        try file("scan/child/nested/first")
        let scope = root + "/scan", excluded = root + "/exclude"
        var seen = [String]()
        let report = try walker(excluding: [excluded]).scan(scope: scope) { item, _, _ in
            seen.append(item.path)
            if seen.count == 1 { XCTAssertEqual(rename(scope, excluded + "/moved"), 0) }
        }
        XCTAssertTrue(report.incomplete)
        XCTAssertEqual(seen, [scope + "/child/nested/first"])
        XCTAssertEqual(report.groups.first?.items.count, 0)
        XCTAssertEqual(report.groups.first?.logicalBytes, 0)
    }

    func testUnlinkedDirectoryCannotPublishTotalsForItsReplacement() throws {
        try directory("child")
        try file("child/first")
        let child = root + "/child"
        var seen = [String]()
        let report = try walker().scan(scope: root) { item, _, _ in
            seen.append(item.path)
            guard seen.count == 1 else { return }
            XCTAssertEqual(unlink(item.path), 0)
            XCTAssertEqual(rmdir(child), 0)
            XCTAssertEqual(mkdir(child, 0o700), 0)
        }
        XCTAssertTrue(report.incomplete)
        XCTAssertEqual(seen, [child + "/first"])
        XCTAssertEqual(report.groups.first?.items.count, 0)
    }

    func testDeepWalkReportsTheChangedDirectoryAndTimesOutAtTheRoot() throws {
        try directory("busy")
        try file("busy/first")
        let folder = root + "/busy"
        try files.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: folder)
        var failed = Set<String>()
        let missing = root + "/missing"
        let unavailable = try walker().walk(scope: missing, deep: true, skipped: { _ in }, failed: { failed.insert($0) },
                                            directory: { _, _ in .descend }) { _, _, _, _ in XCTFail() }
        XCTAssertEqual(unavailable, .incomplete)
        XCTAssertEqual(failed, [missing])
        failed.removeAll()
        let changed = try walker().walk(scope: root, deep: true, skipped: { _ in }, failed: { failed.insert($0) },
                                        directory: { _, _ in .descend }) { item, _, _, _ in
            if item.path == folder + "/first" { XCTAssertEqual(unlink(item.path), 0) }
        }
        XCTAssertEqual(changed, .incomplete)
        XCTAssertEqual(failed, [folder])

        failed.removeAll()
        let timedOut = try walker(seconds: 1).walk(scope: root, deep: true, skipped: { _ in }, failed: { failed.insert($0) },
                                                   directory: { _, depth in
            if depth == 1 { Thread.sleep(forTimeInterval: 1.05) }
            return .descend
        }) { _, _, _, _ in XCTFail("Published a timed-out directory") }
        XCTAssertEqual(timedOut, .incomplete)
        XCTAssertEqual(failed, [root])
    }

    func testTimeoutStopsBetweenEntries() throws {
        try file("first")
        try file("second")
        var count = 0
        let report = try walker(seconds: 1).scan(scope: root) { _, _, _ in
            count += 1
            Thread.sleep(forTimeInterval: 1.05)
        }
        XCTAssertEqual(count, 1)
        XCTAssertTrue(report.incomplete)
        XCTAssertFalse(report.rootUnavailable)
        XCTAssertEqual(report.groups.first?.incomplete, true)
    }
}
