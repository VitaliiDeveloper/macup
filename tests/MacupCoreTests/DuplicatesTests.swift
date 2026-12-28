import Darwin
import XCTest
@testable import MacupCore

final class DuplicatesTests: XCTestCase {
    private let files = FileManager.default
    private let root = "/private/tmp/duplicates-" + UUID().uuidString

    override func setUpWithError() throws {
        try files.createDirectory(atPath: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try files.removeItem(atPath: root)
    }

    private func walker(excluding paths: [String] = [], seconds: Int = 0) throws -> StorageWalker {
        StorageWalker(exclusions: try ScanExclusions(paths: paths), seconds: seconds)
    }

    @discardableResult
    private func file(_ name: String, _ contents: String = "example") throws -> String {
        let path = root + "/" + name
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { throw POSIXError(.EIO) }
        defer { close(descriptor) }
        XCTAssertEqual(write(descriptor, Array(contents.utf8), contents.utf8.count), contents.utf8.count)
        return path
    }

    func testGroupsByContentWithPhysicalPathsAndNoSelections() throws {
        for name in ["private", "private2", "Example.app"] {
            try files.createDirectory(atPath: root + "/" + name, withIntermediateDirectories: false)
        }
        let first = try file("a"), copy = try file("a copy"), other = try file("other", "another")
        let nested = try file("private2/\u{301}雪\t\n ", "another")
        let tiny = try file("1", "x"), twin = try file("2", "x")
        try file("empty", "")
        try file("blank", "")
        for name in ["private/secret", "Example.app/member", ".remote.icloud"] { try file(name) }
        try file("unique", "examplE")
        XCTAssertEqual(symlink(first, root + "/link"), 0)
        XCTAssertEqual(mkfifo(root + "/pipe", 0o600), 0)
        let scanner = try walker(excluding: [root + "/private"])
        let report = scanner.duplicates(scope: root)
        XCTAssertFalse(report.incomplete)
        XCTAssertEqual(report.groups.map { $0.items.map(\.path) }, [[first, copy], [other, nested], [tiny, twin]])
        XCTAssertEqual(report.groups.map(\.logicalBytes), [14, 14, 2])
        for group in report.groups {
            XCTAssertEqual(group.group, "duplicates")
            XCTAssertEqual(group.scope, root)
            XCTAssertFalse(group.truncated || group.incomplete)
            XCTAssertEqual(group.allocatedBytes, group.items.reduce(0) { $0 + $1.allocatedBytes })
        }
        let object = try JSONSerialization.jsonObject(with: Data(report.json.utf8)) as? [String: Any]
        XCTAssertEqual(object?["skipped_packages"] as? Bool, true)
        XCTAssertEqual(object?["skipped_cloud_items"] as? Bool, true)
        let package = scanner.duplicates(scope: root + "/Example.app")
        XCTAssertTrue(package.incomplete)
        XCTAssertTrue(package.groups.isEmpty)
        XCTAssertTrue(package.json.contains("\"skipped_packages\":true"))
        for word in ["pick", "token", "keeper", "saving", "secret", "matched_"] { XCTAssertFalse(report.json.contains(word)) }
        let excluded = scanner.duplicates(scope: root + "/private")
        XCTAssertTrue(excluded.groups.isEmpty)
        XCTAssertFalse(excluded.incomplete)
        XCTAssertTrue(scanner.duplicates(scope: root + "/missing").incomplete)
    }

    func testZeroLengthFilesStayInScansButSkipDuplicateComparison() throws {
        let paths = try ["blank", "empty", "forked"].map { try file($0, "") }
        try file("forked/..namedfork/rsrc")
        let scanner = try walker()
        let report = scanner.duplicates(scope: root)
        XCTAssertFalse(report.incomplete)
        XCTAssertTrue(report.groups.isEmpty)
        let children = try XCTUnwrap(scanner.scan(scope: root).groups.first)
        XCTAssertEqual(children.items.map(\.path).sorted(), paths)
        XCTAssertEqual(children.logicalBytes, 0)
    }

    func testResourceForksExcludePairs() throws {
        for name in ["a", "b"] {
            try file(name, "hello")
            try file(name + "/..namedfork/rsrc", "unique-" + name)
        }
        let report = try walker().duplicates(scope: root) { descriptor, buffer, count in
            XCTFail("Files with resource forks should be skipped before reading data")
            return read(descriptor, buffer, count)
        }
        XCTAssertTrue(report.incomplete)
        XCTAssertTrue(report.groups.isEmpty)
    }

    func testResourceForkAndDeniedAttributeCheckKeepVerifiedPeers() throws {
        guard geteuid() != 0 else { throw XCTSkip("Permission tests require a non-root account") }
        let first = try file("first"), second = try file("second")
        try file("forked")
        try file("forked/..namedfork/rsrc")
        let denied = try file("denied")
        let permissions = Process()
        permissions.executableURL = URL(fileURLWithPath: "/bin/chmod")
        permissions.arguments = ["+a", "everyone deny readextattr", denied]
        try permissions.run()
        permissions.waitUntilExit()
        XCTAssertEqual(permissions.terminationStatus, 0)
        let report = try walker().duplicates(scope: root)
        XCTAssertTrue(report.incomplete)
        XCTAssertEqual(report.groups.map { $0.items.map(\.path) }, [[first, second]])
    }

    func testResourceForkAddedDuringComparisonInvalidatesMatch() throws {
        try file("a")
        try file("b")
        var reads = 0
        let report = try walker().duplicates(scope: root) { descriptor, buffer, count in
            let received = read(descriptor, buffer, count)
            reads += 1
            if reads == 2 { XCTAssertEqual(fsetxattr(descriptor, XATTR_RESOURCEFORK_NAME, "new", 3, 0, 0), 0) }
            return received
        }
        XCTAssertEqual(reads, 2)
        XCTAssertTrue(report.incomplete)
        XCTAssertTrue(report.groups.isEmpty)
    }

    func testHardLinksCountOnceAndClonesAreIndependent() throws {
        let source = try file("source")
        let alias = root + "/hard link"
        XCTAssertEqual(link(source, alias), 0)
        XCTAssertTrue(try walker().duplicates(scope: root).groups.isEmpty)
        let clone = root + "/clone"
        if clonefile(source, clone, 0) != 0 {
            guard errno == ENOTSUP else { return XCTFail("clonefile failed with errno \(errno)") }
            throw XCTSkip("This volume does not support clones")
        }
        let report = try walker().duplicates(scope: root)
        XCTAssertFalse(report.incomplete)
        let group = try XCTUnwrap(report.groups.first)
        XCTAssertEqual(group.logicalBytes, 14)
        XCTAssertEqual(group.items.count, 2)
        XCTAssertTrue(group.items.contains { $0.path == clone })
        XCTAssertTrue(group.items.contains { $0.path == source || $0.path == alias })
    }

    func testManyEqualSizeFilesUseLinearReadsAndUncappedGroups() throws {
        for index in 0..<240 { try file("item-\(index)", index < 120 ? "same" : "\(index)!") }
        try file("single", "unique size")
        var reads = 0
        let report = try walker().duplicates(scope: root) { descriptor, buffer, count in
            reads += 1
            return read(descriptor, buffer, count)
        }
        XCTAssertFalse(report.incomplete)
        XCTAssertEqual(report.groups.count, 1)
        XCTAssertEqual(report.groups.first?.items.count, 120)
        XCTAssertEqual(report.groups.first?.logicalBytes, 480)
        XCTAssertEqual(reads, 240 + 2 * 119)
    }

    func testMatchingDigestsRequireActualBytes() throws {
        for name in ["one", "two", "six"] { try file(name, name) }
        var reads = 0
        let report = try walker().duplicates(scope: root) { descriptor, buffer, count in
            reads += 1
            let received = read(descriptor, buffer, count)
            if reads <= 3 { memset(buffer, 0, count) }
            return received
        }
        XCTAssertTrue(report.incomplete)
        XCTAssertTrue(report.groups.isEmpty)
    }

    func testHugeSparsePairStopsAtFirstDifferentBlock() throws {
        guard pathconf(root, _PC_MIN_HOLE_SIZE) > 0 else { throw XCTSkip("Sparse files required") }
        for name in ["a", "b"] { XCTAssertEqual(truncate(try file(name, name), (1 << 33) + 1), 0) }
        var requested = 0
        let report = try walker().duplicates(scope: root) { descriptor, buffer, count in
            requested += count
            return read(descriptor, buffer, count)
        }
        XCTAssertFalse(report.incomplete)
        XCTAssertTrue(report.groups.isEmpty)
        XCTAssertGreaterThan(requested, 0)
        XCTAssertLessThanOrEqual(requested, 1 << 20)
    }

    func testPartialReadsAcrossBlocksAndDifferentLastByte() throws {
        let common = String(repeating: "a", count: 600_000)
        let first = try file("a", common + "x"), second = try file("b", common + "x")
        try file("c", common + "y")
        var interrupted = false
        let report = try walker().duplicates(scope: root) { descriptor, buffer, count in
            if !interrupted {
                interrupted = true
                errno = EINTR
                return -1
            }
            return read(descriptor, buffer, min(count, 7_777))
        }
        XCTAssertFalse(report.incomplete)
        XCTAssertEqual(report.groups.map { $0.items.map(\.path) }, [[first, second]])
    }

    func testFailedReadAndDeniedFileKeepOtherMatches() throws {
        guard geteuid() != 0 else { throw XCTSkip("Permission tests require a non-root account") }
        let denied = try file("denied")
        XCTAssertEqual(chmod(denied, 0), 0)
        defer { XCTAssertEqual(chmod(denied, 0o600), 0) }
        for index in 0..<3 { try file("readable-\(index)") }
        var failed = false
        let report = try walker().duplicates(scope: root) { descriptor, buffer, count in
            if !failed {
                failed = true
                errno = EIO
                return -1
            }
            return read(descriptor, buffer, count)
        }
        XCTAssertTrue(report.incomplete)
        XCTAssertEqual(report.groups.first?.items.count, 2)
        XCTAssertFalse(report.json.contains("denied"))
    }

    func testReplacementWithIdenticalBytesBetweenHashAndVerificationIsSkipped() throws {
        let replacement = try file("staged.icloud")
        for index in 0..<3 { try file("item-\(index)") }
        var reads = 0, replaced = ""
        let report = try walker().duplicates(scope: root) { descriptor, buffer, count in
            reads += 1
            if reads == 1 {
                var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
                XCTAssertEqual(fcntl(descriptor, F_GETPATH, &path), 0)
                replaced = String(cString: path)
            }
            if reads == 3 { XCTAssertEqual(rename(replacement, replaced), 0) }
            return read(descriptor, buffer, count)
        }
        XCTAssertTrue(report.incomplete)
        XCTAssertEqual(report.groups.first?.items.count, 2)
        XCTAssertFalse(report.json.contains(replaced))
        XCTAssertEqual(try String(contentsOfFile: replaced, encoding: .utf8), "example")
    }

    func testSameLengthWriteDuringVerificationDropsOnlyChangedReference() throws {
        for index in 0..<3 { try file("item-\(index)") }
        var reads = 0, changed = ""
        let report = try walker().duplicates(scope: root) { descriptor, buffer, count in
            reads += 1
            let received = read(descriptor, buffer, count)
            if reads == 4 {
                var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
                XCTAssertEqual(fcntl(descriptor, F_GETPATH, &path), 0)
                changed = String(cString: path)
                let writer = open(changed, O_WRONLY | O_NOFOLLOW_ANY)
                XCTAssertGreaterThanOrEqual(writer, 0)
                XCTAssertEqual(write(writer, "changed", 7), 7)
                close(writer)
            }
            return received
        }
        XCTAssertFalse(changed.isEmpty)
        XCTAssertTrue(report.incomplete)
        XCTAssertEqual(report.groups.first?.items.count, 2)
        XCTAssertFalse(report.json.contains(changed))
    }

    func testSymlinkSwapIntoExcludedDirectoryStopsFurtherReads() throws {
        let folder = root + "/folder", excluded = root + "/private"
        try files.createDirectory(atPath: folder, withIntermediateDirectories: false)
        try files.createDirectory(atPath: excluded, withIntermediateDirectories: false)
        for name in ["a", "b"] { try file("folder/" + name, String(repeating: "a", count: 700_000)) }
        var reads = 0
        let report = try walker(excluding: [excluded]).duplicates(scope: root) { descriptor, buffer, count in
            reads += 1
            let received = read(descriptor, buffer, count)
            if reads == 1 {
                XCTAssertEqual(rename(folder, excluded + "/moved"), 0)
                XCTAssertEqual(symlink(excluded + "/moved", folder), 0)
            }
            return received
        }
        XCTAssertEqual(reads, 1)
        XCTAssertTrue(report.incomplete)
        XCTAssertTrue(report.groups.isEmpty)
    }

    func testExcludedAncestorReplacementStopsReadsEvenWithTheSameFileAndPath() throws {
        let parent = root + "/parent", excluded = root + "/private"
        try files.createDirectory(atPath: parent + "/inside", withIntermediateDirectories: true)
        try files.createDirectory(atPath: excluded, withIntermediateDirectories: false)
        for name in ["a", "b"] { try file("parent/inside/" + name, String(repeating: "x", count: 700_000)) }
        var reads = 0
        let report = try walker(excluding: [excluded]).duplicates(scope: root) { descriptor, buffer, count in
            reads += 1
            let received = read(descriptor, buffer, count)
            if reads == 1 {
                XCTAssertEqual(rename(parent, root + "/previous"), 0)
                XCTAssertEqual(rename(excluded, parent), 0)
                XCTAssertEqual(rename(root + "/previous/inside", parent + "/inside"), 0)
            }
            return received
        }
        XCTAssertEqual(reads, 1)
        XCTAssertTrue(report.incomplete)
        XCTAssertTrue(report.groups.isEmpty)
    }

    func testLaterReadsInvalidatePreviousGroupsAfterAncestorReplacement() throws {
        let parent = root + "/parent"
        try files.createDirectory(atPath: parent + "/inside", withIntermediateDirectories: true)
        for name in ["a", "b", "cc", "dd"] { try file("parent/inside/" + name, String(repeating: "x", count: name.count)) }
        var reads = 0
        let report = try walker().duplicates(scope: root) { descriptor, buffer, count in
            reads += 1
            let received = read(descriptor, buffer, count)
            if reads == 3 {
                XCTAssertEqual(rename(parent, root + "/previous"), 0)
                XCTAssertEqual(mkdir(parent, 0o700), 0)
                XCTAssertEqual(rename(root + "/previous/inside", parent + "/inside"), 0)
            }
            return received
        }
        XCTAssertTrue(report.incomplete)
        XCTAssertTrue(report.groups.isEmpty)
    }

    func testDeadlineStopsInsideComparisonAndRestoresThreadPolicy() throws {
        for name in ["a", "b"] { try file(name, String(repeating: "a", count: 700_000)) }
        let policy = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
        let previous = getiopolicy_np(policy, IOPOL_SCOPE_THREAD)
        var reads = 0
        let report = try walker(seconds: 1).duplicates(scope: root) { descriptor, buffer, count in
            reads += 1
            XCTAssertEqual(getiopolicy_np(policy, IOPOL_SCOPE_THREAD), IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
            usleep(1_050_000)
            return read(descriptor, buffer, count)
        }
        XCTAssertEqual(reads, 1)
        XCTAssertTrue(report.incomplete)
        XCTAssertTrue(report.groups.isEmpty)
        XCTAssertEqual(getiopolicy_np(policy, IOPOL_SCOPE_THREAD), previous)
    }
}
