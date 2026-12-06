@testable import MacupCore
import XCTest

/// ClaudeProjects: which folder a project dir belongs to, what class a gone one falls in, and what a session holds.
final class AIChatsScanTests: AIChatsTestCase {
    func scan(fallback: [String] = []) -> [String: ChatProject] {
        Dictionary(uniqueKeysWithValues: ClaudeProjects.scan(home: home, fallbackCwds: fallback).map { (Cleaners.base($0.dir), $0) })
    }

    func testEncodeReplacesEveryNonAlphanumeric() {
        XCTAssertEqual(ClaudeProjects.encode("/Users/me/a.b/.claude/worktrees/x-1"), "-Users-me-a-b--claude-worktrees-x-1")
        XCTAssertEqual(ClaudeProjects.encode("/a/é😀"), "-a----")
    }

    func testSessionIDIsALowercaseUUID() {
        XCTAssertTrue(ClaudeProjects.isSessionID("0b3f6a2e-1c4d-4e5f-8a9b-0c1d2e3f4a5b"))
        for name in ["0B3F6A2E-1C4D-4E5F-8A9B-0C1D2E3F4A5B", "0b3f6a2e-1c4d-4e5f-8a9b-0c1d2e3f4a5", "0b3f6a2e1c4d-4e5f-8a9b-0c1d2e3f4a5b0", "memory",
                     "1a2b-3c", "0b3f6a2e-1c4d-4e5f-8a9b-0c1d2e3f4a5g", ""] {
            XCTAssertFalse(ClaudeProjects.isSessionID(name), name)
        }
    }

    func testClassFromTranscriptCwd() {
        folder("Projects/Live")
        let live = session(cwd: home + "/Projects/Live"), worktree = session(cwd: home + "/Projects/App/.claude/worktrees/w")
        let temporary = session(cwd: "/private/tmp/macup-test-\(Self.uuid())/scratchpad/p"), gone = session(cwd: home + "/Projects/Gone")
        let found = scan()
        XCTAssertEqual(found[Cleaners.base(live.dir)]?.kind, .live)
        XCTAssertEqual(found[Cleaners.base(worktree.dir)]?.kind, .worktree)
        XCTAssertEqual(found[Cleaners.base(temporary.dir)]?.kind, .temporary)
        XCTAssertEqual(found[Cleaners.base(gone.dir)]?.kind, .project)
        XCTAssertEqual(found[Cleaners.base(gone.dir)]?.folder, home + "/Projects/Gone")
    }

    func testNoMatchingCwdIsUnknown() {
        session(cwd: home + "/Projects/Other", dir: "-Users-me-app")
        XCTAssertEqual(scan()["-Users-me-app"]?.kind, .unknown)
        XCTAssertNil(scan()["-Users-me-app"]?.folder)
    }

    func testFallbackCwdResolvesMemoryOnlyDir() {
        let cwd = home + "/Projects/IsThatRight", name = ClaudeProjects.encode(cwd)
        write(".claude/projects/\(name)/memory/a.md")
        let project = scan(fallback: ["/elsewhere", cwd])[name]
        XCTAssertEqual(project?.kind, .project)
        XCTAssertEqual(project?.memory, projects + "/" + name + "/memory")
        XCTAssertEqual(project?.sessions.count, 0)
    }

    func testAmbiguousEncodingPrefersExistingFolder() {
        folder("a-b")
        let first = session(cwd: home + "/a.b", days: 1)
        session(cwd: home + "/a-b", days: 5, dir: Cleaners.base(first.dir))
        XCTAssertEqual(scan()[Cleaners.base(first.dir)]?.kind, .live)
        XCTAssertEqual(scan()[Cleaners.base(first.dir)]?.folder, home + "/a-b")
    }

    func testOutsideHomeAndTmpIsNotGone() {
        let away = session(cwd: "/Volumes/Ext-\(Self.uuid())/p")
        XCTAssertEqual(scan()[Cleaners.base(away.dir)]?.kind, .unknown)
    }

    func testSymlinkToMissingDiskIsNotGone() throws {
        try FileManager.default.createSymbolicLink(atPath: home + "/Projects", withDestinationPath: "/Volumes/Missing-\(Self.uuid())")
        let away = session(cwd: home + "/Projects/app")
        XCTAssertEqual(scan()[Cleaners.base(away.dir)]?.kind, .unknown)
    }

    func testLibraryPathIsNotGone() {
        let library = session(cwd: home + "/Library/x")
        XCTAssertEqual(scan()[Cleaners.base(library.dir)]?.kind, .unknown)
    }

    func testSessionPathsSizeAndAge() throws {
        let first = session(cwd: home + "/Projects/Gone"), second = Self.uuid()
        write(".claude/projects/\(Cleaners.base(first.dir))/\(first.id)/subagents/a.jsonl", String(repeating: "y", count: 20000))
        write(".claude/file-history/\(first.id)/x", String(repeating: "z", count: 9000))
        write(".claude/projects/\(Cleaners.base(first.dir))/\(second)/tool-results/r.txt")
        let files = [first.dir + "/" + first.id + ".jsonl", first.dir + "/" + first.id, home + "/.claude/file-history/" + first.id]
        files.forEach { age($0, days: 10) }
        let newest = Date().addingTimeInterval(-3 * day)
        try FileManager.default.setAttributes([.modificationDate: newest], ofItemAtPath: files[1] + "/subagents/a.jsonl")
        let sessions = Dictionary(uniqueKeysWithValues: (scan()[Cleaners.base(first.dir)]?.sessions ?? []).map { ($0.id, $0) })
        let one = try XCTUnwrap(sessions[first.id])
        XCTAssertEqual(one.paths, files)
        XCTAssertFalse(one.orphaned)
        XCTAssertEqual(one.newest.timeIntervalSince1970, newest.timeIntervalSince1970, accuracy: 1)
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        process.arguments = ["-sk"] + files
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        let du = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n")
            .compactMap { Int64($0.split(separator: "\t").first ?? "") }.reduce(0, +)
        XCTAssertEqual(Double(one.kb), Double(du), accuracy: 4)
        XCTAssertEqual(sessions[second]?.orphaned, true)
        XCTAssertEqual(sessions[second]?.paths, [first.dir + "/" + second])
    }

    func testNonSessionFolderIgnored() {
        let project = session(cwd: home + "/Projects/Gone")
        write(".claude/projects/\(Cleaners.base(project.dir))/cache/x")
        write(".claude/projects/\(Cleaners.base(project.dir))/notes.jsonl")
        write(".claude/projects/\(Cleaners.base(project.dir))/\(project.id).desktop-released.json")
        write(".claude/projects/\(Cleaners.base(project.dir))/\(Self.uuid())")
        XCTAssertEqual(scan()[Cleaners.base(project.dir)]?.sessions.map(\.id), [project.id])
    }

    func testSharedEditBackupsStayWithNeither() {
        let id = Self.uuid()
        session(cwd: home + "/Projects/One", id: id)
        session(cwd: home + "/Projects/Two", id: id)
        write(".claude/file-history/\(id)/x")
        for project in scan().values { XCTAssertFalse(project.sessions.flatMap(\.paths).contains { $0.contains("file-history") }) }
    }

    func testSharedIdAndProtectedFilesAreKept() {
        let shared = Self.uuid(), plain = session(cwd: home + "/Projects/One")
        session(cwd: home + "/Projects/One", id: shared)
        session(cwd: home + "/Projects/Two", id: shared)
        let odd = session(cwd: home + "/Projects/One")
        write(".claude/projects/\(Cleaners.base(odd.dir))/\(odd.id)/notes/Memory.md")
        let sessions = scan().values.flatMap(\.sessions)
        XCTAssertEqual(Set(sessions.filter(\.kept).map(\.id)), [shared, odd.id])
        XCTAssertFalse(sessions.first { $0.id == plain.id }!.kept)
    }

    func testOrphanLeavesEditBackupsToAITools() {
        let id = Self.uuid()
        write(".claude/projects/-Users-me-app/\(id)/tool-results/r.txt")
        write(".claude/file-history/\(id)/x")
        XCTAssertEqual(scan()["-Users-me-app"]?.sessions.first?.paths, [projects + "/-Users-me-app/" + id])
    }

    func testUnreadableEntryNeverLooksOld() throws {
        let project = session(cwd: home + "/Projects/Gone")
        write(".claude/projects/\(Cleaners.base(project.dir))/\(project.id)/locked/x")
        age(project.dir, days: 30)
        chmod(project.dir + "/" + project.id + "/locked", 0o000)
        defer { chmod(project.dir + "/" + project.id + "/locked", 0o755) }
        XCTAssertEqual(Size.walk(project.dir + "/" + project.id).newest, Int.max)
        XCTAssertEqual(Size.walk(project.dir + "/missing").newest, 0)
    }

    /// A folder macup may not look into (privacy settings) is not gone.
    func testFolderThatCannotBeLookedIntoIsNotGone() {
        folder("Private")
        let hidden = session(cwd: home + "/Private/app")
        chmod(home + "/Private", 0o000)
        defer { chmod(home + "/Private", 0o755) }
        XCTAssertEqual(scan()[Cleaners.base(hidden.dir)]?.kind, .unknown)
    }

    func testEmptyMemoryIsNil() {
        let project = session(cwd: home + "/Projects/Gone")
        folder(".claude/projects/\(Cleaners.base(project.dir))/memory/sub")
        XCTAssertNil(scan()[Cleaners.base(project.dir)]?.memory)
    }

    func testSymlinkedProjectsFolderScansNothing() throws {
        session(cwd: home + "/Projects/Gone", dir: "x")
        try FileManager.default.moveItem(atPath: projects, toPath: home + "/real-projects")
        try FileManager.default.createSymbolicLink(atPath: projects, withDestinationPath: home + "/real-projects")
        XCTAssertTrue(ClaudeProjects.scan(home: home, fallbackCwds: []).isEmpty)
        XCTAssertTrue(ClaudeProjects.transcriptIDs(home: home).isEmpty)
    }

    func testSymlinkedSessionAndDirSkipped() throws {
        let project = session(cwd: home + "/Projects/Gone"), id = Self.uuid()
        folder("elsewhere/session")
        try FileManager.default.createSymbolicLink(atPath: project.dir + "/" + id, withDestinationPath: home + "/elsewhere/session")
        try FileManager.default.createSymbolicLink(atPath: projects + "/-linked", withDestinationPath: project.dir)
        let found = scan()
        XCTAssertEqual(found[Cleaners.base(project.dir)]?.sessions.map(\.id), [project.id])
        XCTAssertNil(found["-linked"])
    }

    func testLongLineIsCapped() throws {
        folder("Projects/Live")
        let cwd = home + "/Projects/Live", name = ClaudeProjects.encode(cwd)
        // the live folder is named only at the end of a 3 MB line: a reader that held that line whole would find it
        let long = "{\"pad\":\"" + String(repeating: "a", count: 3 << 20) + "\",\"cwd\":\"\(cwd)\"}\n"
        let file = projects + "/" + name + "/" + Self.uuid() + ".jsonl"
        write(file, long + "{\"cwd\":\"\(home)/Projects.Live\"}\n")
        XCTAssertEqual(ClaudeProjects.firstMatches(in: file, dir: name, maxLine: 1 << 20), [home + "/Projects.Live"])
        XCTAssertEqual(ClaudeProjects.firstMatches(in: file, dir: name, maxLine: 4 << 20), [cwd])
    }

    func testEscapedCwdIsRead() {
        let line = Data("{\"cwd\":\"/a/\\\"q\\\"/\\u00e9\",\"x\":1,\"cwd\":\"/b\"}".utf8)
        XCTAssertEqual(ClaudeProjects.cwds(in: line), ["/a/\"q\"/é", "/b"])
    }

    func testWorkspaceGoneUnchanged() {
        folder("Projects/here")
        XCTAssertEqual(Cleaners.workspaceGone(.string("file://" + home + "/Projects/gone"), home: home), true)
        XCTAssertEqual(Cleaners.workspaceGone(.string("file://" + home + "/Projects/here"), home: home), false)
        XCTAssertEqual(Cleaners.workspaceGone(.string("file://" + home + "/Library/gone"), home: home), false)
    }

    /// Turning Desktop & Documents in iCloud off, or signing out, leaves new empty folders while the files stay in iCloud Drive.
    func testDocumentsLeftInICloudDriveAreNotGone() {
        folder("Documents")
        XCTAssertTrue(Cleaners.folderGone(home + "/Documents/Projects/app", home: home), "Documents on this Mac only")
        folder("Library/Mobile Documents/com~apple~CloudDocs/Documents/Projects")
        XCTAssertFalse(Cleaners.folderGone(home + "/Documents/Projects/app", home: home))
        folder("Desktop")
        XCTAssertTrue(Cleaners.folderGone(home + "/Desktop/app", home: home), "only Documents is in iCloud Drive")
    }

    func testDesktopSyncedWithICloudIsNotGone() throws {
        folder("Desktop")
        folder("Library/Mobile Documents/com~apple~CloudDocs")
        try FileManager.default.createSymbolicLink(atPath: home + "/Library/Mobile Documents/com~apple~CloudDocs/Desktop", withDestinationPath: home + "/Desktop")
        XCTAssertFalse(Cleaners.folderGone(home + "/Desktop/app", home: home))
    }

    func testUnreadableICloudDriveKeepsDocuments() {
        folder("Documents")
        folder("Library/Mobile Documents/com~apple~CloudDocs")
        chmod(home + "/Library/Mobile Documents", 0)
        defer { chmod(home + "/Library/Mobile Documents", 0o755) }
        XCTAssertFalse(Cleaners.folderGone(home + "/Documents/app", home: home))
    }

    func testFinderSettingKeepsDocumentsInICloud() throws {
        folder("Documents")
        folder("Library/Preferences")
        let finder = try PropertyListSerialization.data(fromPropertyList: ["FXICloudDriveDocuments": true, "FXICloudDriveDesktop": false], format: .binary, options: 0)
        FileManager.default.createFile(atPath: home + "/Library/Preferences/com.apple.finder.plist", contents: finder)
        XCTAssertFalse(Cleaners.folderGone(home + "/Documents/app", home: home))
        folder("Desktop")
        XCTAssertTrue(Cleaners.folderGone(home + "/Desktop/app", home: home))
    }

    /// my-app and my_app share a dir: each session takes its own transcript's folder, so the live one's chats are never "gone".
    func testMixedCwdsInOneDir() {
        folder("Projects/my-app")
        let live = session(cwd: home + "/Projects/my-app"), name = Cleaners.base(live.dir)
        let gone = session(cwd: home + "/Projects/my_app", dir: name)
        let unclear = Self.uuid()
        write(".claude/projects/\(name)/\(unclear).jsonl", "{\"cwd\":\"/elsewhere\"}\n")
        let project = scan()[name], sessions = Dictionary(uniqueKeysWithValues: (project?.sessions ?? []).map { ($0.id, $0) })
        XCTAssertEqual(sessions[live.id]?.kind, .live)
        XCTAssertEqual(sessions[gone.id]?.kind, .project)
        XCTAssertEqual(sessions[gone.id]?.folder, home + "/Projects/my_app")
        XCTAssertEqual(sessions[unclear]?.kind, .unknown)
        XCTAssertEqual(project?.kind, .live)
        XCTAssertEqual(project?.folder, home + "/Projects/my-app")
    }

    func testSessionWithoutItsOwnCwdTakesTheDirsOnlyFolder() {
        let gone = session(cwd: home + "/Projects/Gone"), other = Self.uuid()
        write(".claude/projects/\(Cleaners.base(gone.dir))/\(other).jsonl", "{\"type\":\"summary\"}\n")
        let sessions = scan()[Cleaners.base(gone.dir)]?.sessions ?? []
        XCTAssertEqual(sessions.first { $0.id == other }?.kind, .project)
    }
}
