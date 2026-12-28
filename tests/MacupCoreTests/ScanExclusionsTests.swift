import XCTest
@testable import MacupCore

final class ScanExclusionsTests: XCTestCase {
    let files = FileManager.default
    let root = "/private/tmp/scan-" + UUID().uuidString

    override func setUpWithError() throws {
        try files.createDirectory(atPath: root + "/private/child", withIntermediateDirectories: true)
        try files.createDirectory(atPath: root + "/private2", withIntermediateDirectories: false)
        try Data("secret".utf8).write(to: URL(fileURLWithPath: root + "/private/child/file"))
        try files.createSymbolicLink(atPath: root + "/alias", withDestinationPath: root + "/private")
    }

    override func tearDownWithError() throws {
        try files.removeItem(atPath: root)
    }

    func testRootDescendantsAndPrefixes() throws {
        let directory = root + "/private"
        let exclusions = try ScanExclusions(paths: [directory, directory + "/", directory])
        XCTAssertTrue(exclusions.excludes(directory))
        XCTAssertTrue(exclusions.excludes(directory + "/child/file"))
        XCTAssertFalse(exclusions.excludes(root))
        XCTAssertFalse(exclusions.excludes(root + "/private2"))
        XCTAssertTrue(try ScanExclusions(paths: ["/"]).excludes(root))
        XCTAssertFalse(try ScanExclusions(paths: []).excludes(directory))
        if files.fileExists(atPath: root + "/PRIVATE") {
            XCTAssertTrue(exclusions.excludes(root + "/PRIVATE/child"))
        }
    }

    func testLookupFailuresStillFailClosed() throws {
        let exclusions = try ScanExclusions(paths: [root + "/private"])
        XCTAssertEqual(exclusions.exclusion(of: root + "/private/child"), true)
        XCTAssertEqual(exclusions.exclusion(of: root + "/private2"), false)
        for path in ["relative", root + "/missing", root + "/alias", root + "/alias/child"] {
            XCTAssertNil(exclusions.exclusion(of: path), path)
            XCTAssertTrue(exclusions.excludes(path), path)
        }
    }

    func testInvalidDirectories() {
        for path in ["", ".", "relative", root + "/missing", root + "\0suffix", root + "/private/child/file",
                     root + "/alias", root + "/alias/child", root + "/private/../private2"] {
            XCTAssertThrowsError(try ScanExclusions(paths: [root, path]))
        }
    }

    func testIdentityAndLinkSwaps() throws {
        let directory = root + "/private"
        let exclusions = try ScanExclusions(paths: [directory])
        try files.moveItem(atPath: directory, toPath: root + "/renamed")
        try files.createSymbolicLink(atPath: directory, withDestinationPath: root + "/private2")
        XCTAssertTrue(exclusions.excludes(directory))
        XCTAssertTrue(exclusions.excludes(directory + "/nested"))
        XCTAssertTrue(exclusions.excludes(root + "/renamed/child/file"))
        XCTAssertFalse(exclusions.excludes(root + "/private2"))
    }

    func testExactNames() throws {
        let directory = root + "/ \t資料\n "
        try files.createDirectory(atPath: directory, withIntermediateDirectories: false)
        let exclusions = try ScanExclusions(paths: [directory])
        XCTAssertEqual(exclusions.paths.first?.utf8.map { $0 }, Array(directory.utf8))
        XCTAssertTrue(exclusions.excludes(directory))
    }

    func testReplacementUnderRenamedParent() throws {
        let parent = root + "/private", renamed = root + "/renamed"
        let alias = files.fileExists(atPath: parent + "/CHILD") ? "CHILD" : "child"
        let exclusions = try ScanExclusions(paths: [parent + "/" + alias + "/"])
        try files.moveItem(atPath: parent, toPath: renamed)
        try files.moveItem(atPath: renamed + "/child", toPath: renamed + "/old")
        try files.createDirectory(atPath: renamed + "/child/new", withIntermediateDirectories: true)
        XCTAssertTrue(exclusions.excludes(renamed + "/old/file"))
        XCTAssertTrue(exclusions.excludes(renamed + "/child"))
        XCTAssertTrue(exclusions.excludes(renamed + "/" + alias + "/new"))
        XCTAssertFalse(exclusions.excludes(renamed))
    }
}
