@testable import MacupCore
import XCTest

extension EventsTests {
    func testStorageOnlyInRequestedDeepResults() throws {
        let path = home + "/ a\t\n雪\"\\ "
        try Data("1234567".utf8).write(to: URL(fileURLWithPath: path))
        var metadata = stat()
        XCTAssertEqual(lstat(path, &metadata), 0)
        let allocated = metadata.st_blocks * 512
        let modified = Int64(metadata.st_mtimespec.tv_sec)
        let item = StorageItem(path: path, logicalBytes: metadata.st_size, allocatedBytes: allocated, modified: modified)
        let group = StorageGroup(group: "children", scope: home, logicalBytes: 7, allocatedBytes: allocated, items: [item])
        let report = StorageReport(scope: home, groups: [group])
        let expectedItem: [String: Any] = [
            "path": path, "logical_bytes": 7, "allocated_bytes": allocated, "modified": modified
        ]
        let expectedGroup: [String: Any] = [
            "group": "children", "scope": home, "incomplete": false, "truncated": false,
            "logical_bytes": 7, "allocated_bytes": allocated, "items": [expectedItem]
        ]
        let expectedObject: NSDictionary = ["scope": home, "incomplete": false, "groups": [expectedGroup]]
        XCTAssertEqual(try object(report.json) as NSDictionary, expectedObject)

        for flags in [[], ["--deep"], ["--deep", "--events"]] {
            let run = try makeRun(["check", "--json"] + flags)
            if flags.contains("--events") { run.events = Events(fd: -1) }
            func result() throws -> [String: Any] {
                try object(Summary.json(run, freeAfter: 0, newer: "", seconds: 0))
            }
            XCTAssertNil(try result()["storage"])
            let cleanable = try result()["cleanable"] as? NSArray
            run.storage = report
            let output = try result()
            XCTAssertEqual(output["schema"] as? Int, 1)
            XCTAssertEqual(output["storage"] as? NSDictionary, flags.contains("--deep") ? expectedObject : nil)
            XCTAssertEqual(output["cleanable"] as? NSArray, cleanable)
        }
    }

    func testStoragePartialAndChanges() throws {
        let partial = StorageGroup(group: "children", scope: home, incomplete: true, truncated: true, deltaBytes: -4096)
        let missing = StorageGroup(group: "archives", scope: home, baselineMissing: true)
        let report = StorageReport(scope: home, groups: [partial, missing], matchedLogicalBytes: 0, matchedAllocatedBytes: 0)
        let output = try object(report.json)
        XCTAssertEqual(output["incomplete"] as? Bool, true)
        XCTAssertEqual(output["matched_logical_bytes"] as? Int, 0)
        XCTAssertEqual(output["matched_allocated_bytes"] as? Int, 0)
        let groups = try XCTUnwrap(output["groups"] as? [[String: Any]])
        XCTAssertEqual(groups.first?["truncated"] as? Bool, true)
        XCTAssertEqual(groups.first?["delta_bytes"] as? Int, -4096)
        XCTAssertNil(groups.first?["baseline_missing"])
        XCTAssertEqual(groups.last?["baseline_missing"] as? Bool, true)
        XCTAssertNil(groups.last?["delta_bytes"])
    }
}
