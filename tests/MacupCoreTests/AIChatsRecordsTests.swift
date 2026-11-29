@testable import MacupCore
import XCTest

/// AppRecords: Claude.app's session records, and the guard that refuses a format macup does not know.
final class AIChatsRecordsTests: AIChatsTestCase {
    func load(_ ids: Set<String> = [], hosts: Set<String> = []) -> AppRecords {
        AppRecords.load(home: home, apps: [home + "/Apps"], transcriptIDs: ids, hosts: hosts, now: Date())
    }

    func isUnreadable(_ records: AppRecords) -> Bool {
        if case .unreadable = records { return true }
        return false
    }

    func testAbsentFolder() {
        guard case .absent = load() else { return XCTFail("not absent") }
        XCTAssertTrue(load().visibleIDs().isEmpty)
    }

    /// The real folder holds more than session records: none of it is a session, and none of it makes the records unreadable.
    func testRealLayoutLoads() {
        let shown = Self.uuid(), hidden = Self.uuid()
        record(shown, archived: false)
        record(hidden, archived: true)
        write(records + "/local_\(Self.uuid()).json", "{\"sessionId\":\"x\",\"isArchived\":true,\"cwd\":\"/somewhere\"}")
        write(records + "/scheduled-tasks.json", "{\"scheduledTasks\":[]}")
        write(records + "/account-plugins-sent.json", "[]")
        write(records + "/archived-sessions.idx", "{\"v\":1,\"archived\":[]}")
        write(records + "/deleted_\(Self.uuid())", "1793550422016")
        write(records + "/backlog/tasks.json", "{")
        write(AppRecords.folder(home) + "/.DS_Store", "\0")
        let records = load()
        guard case .loaded(let sessions) = records else { return XCTFail("not loaded") }
        XCTAssertEqual(sessions.count, 3)
        XCTAssertEqual(records.visibleIDs(), [shown])
        XCTAssertEqual(records.archivedIDs(), [hidden])
        XCTAssertTrue(records.cwds().contains("/somewhere"))
    }

    func testBothIdsCount() {
        let first = Self.uuid(), last = Self.uuid()
        write(records + "/local_a.json", "{\"cliSessionId\":\"\(first)\",\"lastAssistantCliSessionId\":\"\(last)\",\"isArchived\":false,\"lastActivityAt\":1}")
        XCTAssertEqual(load().visibleIDs(), [first, last])
    }

    func testNumericArchivedFlagCountsAsShown() {
        let id = Self.uuid()
        record(Self.uuid(), archived: true)
        write(records + "/local_c.json", "{\"cliSessionId\":\"\(id)\",\"isArchived\":1,\"lastActivityAt\":1}")
        XCTAssertEqual(load().visibleIDs(), [id])
    }

    func testMissingArchivedFlagCountsAsShown() {
        let id = Self.uuid()
        record(Self.uuid(), archived: true)
        write(records + "/local_b.json", "{\"cliSessionId\":\"\(id)\",\"lastActivityAt\":1}")
        XCTAssertEqual(load().visibleIDs(), [id])
    }

    func testUnparsableFileMakesUnreadable() {
        record(Self.uuid(), archived: false)
        write(records + "/local_x.json", "{")
        XCTAssertTrue(isUnreadable(load()))
    }

    func testUnlistableFolderMakesUnreadable() {
        record(Self.uuid(), archived: false)
        chmod(records, 0o300)
        defer { chmod(records, 0o755) }
        XCTAssertTrue(isUnreadable(load()))
    }

    /// No record at all, or records under a new file name: nothing protects what the app shows, so nothing is offered.
    func testNoRecordsOfferNothing() {
        write(records + "/scheduled-tasks.json", "{}")
        guard case .empty = load() else { return XCTFail("not empty") }
        write(records + "/session_\(Self.uuid()).json", "{\"cliSessionId\":\"\(Self.uuid())\",\"isArchived\":false}")
        guard case .empty = load() else { return XCTFail("not empty") }
        XCTAssertFalse(load().readable)
    }

    /// An update that renames the keys only in the records it writes from now on: the old records still look right.
    func testRenamedKeysInNewRecordsMakeUnreadable() {
        (0..<3).forEach { _ in record(Self.uuid(), archived: true) }
        write(records + "/local_new.json", "{\"sessionUuid\":\"\(Self.uuid())\",\"isArchived\":false,\"lastActivityAt\":1}")
        XCTAssertTrue(isUnreadable(load()))
        write(records + "/local_new.json", "{\"cliSessionId\":\"\(Self.uuid())\",\"isArchived\":false,\"lastActive\":1}")
        XCTAssertTrue(isUnreadable(load()))
    }

    func testRenamedKeysMakeUnreadable() {
        for _ in 0..<3 { write(records + "/local_\(Self.uuid()).json", "{\"sessionId\":\"\(Self.uuid())\",\"archived\":false}") }
        XCTAssertTrue(isUnreadable(load()))
    }

    func testRecentRecordsWithoutTranscriptsMakeUnreadable() {
        let ids = (0..<4).map { _ in Self.uuid() }
        ids.forEach { record($0, archived: false, activeDaysAgo: 1) }
        XCTAssertTrue(isUnreadable(load([ids[0]])))
        XCTAssertFalse(isUnreadable(load([ids[0], ids[1]])))
    }

    func testTerminalOnlyUserIsNotLockedOut() {
        let ids = (0..<50).map { _ in Self.uuid() }
        record(ids[0], archived: false, activeDaysAgo: 1)
        record(ids[1], archived: false, activeDaysAgo: 2)
        guard case .loaded = load(Set(ids)) else { return XCTFail("locked out") }
    }

    /// No record active in a week: the share of recent records found says nothing, so only a session Claude.app runs now
    /// without its record (below) refuses them. Claude.app rewrites records and other files in that folder long after their
    /// activity, so neither the folder's time nor the records' own tells a moved format apart from an archive or a delete.
    func testNoRecentRecordsPassGuardWhileNoAppSessionMissesItsRecord() {
        (0..<4).forEach { _ in record(Self.uuid(), archived: false, activeDaysAgo: 30) }
        guard case .loaded = load() else { return XCTFail("not loaded") }
        XCTAssertTrue(isUnreadable(load(hosts: ["local_\(Self.uuid())"])))
    }

    /// A session Claude.app runs now names its record; one that is not there means the records are kept elsewhere.
    func testRunningAppSessionWithoutItsRecordIsUnreadable() {
        let id = Self.uuid(), name = record(id, archived: false, activeDaysAgo: 0)
        guard case .loaded = load([id], hosts: [name]) else { return XCTFail("its record is there") }
        XCTAssertTrue(isUnreadable(load([id], hosts: [name, "local_\(Self.uuid())"])))
        XCTAssertTrue(isUnreadable(AppRecords.load(home: home + "/elsewhere", apps: [], transcriptIDs: [], hosts: [name], now: Date())), "no Claude folder at all")
    }

    /// Claude.app installed, its support folder not there: not "no Claude.app".
    func testInstalledAppWithoutItsFolderIsUnreadable() {
        folder("Apps/Claude.app/Contents")
        XCTAssertTrue(isUnreadable(load()))
    }

    func testIsoDates() {
        XCTAssertEqual(AppRecords.date("2026-11-01T10:00:00Z")?.timeIntervalSince1970, 1_793_527_200)
        XCTAssertEqual(AppRecords.date("2026-11-01T10:00:00.500Z")?.timeIntervalSince1970, 1_793_527_200.5)
        XCTAssertEqual(AppRecords.date(NSNumber(value: 1_793_527_200_000))?.timeIntervalSince1970, 1_793_527_200)
        XCTAssertNil(AppRecords.date(NSNumber(value: true)))
    }

    /// A Claude folder on a disk that is not mounted is not "no Claude.app".
    func testClaudeFolderOnMissingDiskIsUnreadable() throws {
        folder("Library/Application Support")
        try FileManager.default.createSymbolicLink(atPath: home + "/Library/Application Support/Claude", withDestinationPath: "/Volumes/Missing-\(Self.uuid())")
        XCTAssertTrue(isUnreadable(load()))
        XCTAssertFalse(load().readable)
    }

    func testClaudeFolderWithoutRecordsOffersNothing() {
        folder("Library/Application Support/Claude")
        guard case .empty = load() else { return XCTFail("not empty") }
        XCTAssertFalse(load().readable)
    }

    func testNonObjectRecordIsUnreadable() {
        (0..<3).forEach { _ in record(Self.uuid(), archived: true) }
        write(records + "/local_list.json", "[]")
        XCTAssertTrue(isUnreadable(load()))
    }
}
