@testable import MacupCore
import XCTest

extension EventsTests {
    private func deepFolder(_ relative: String) throws {
        try FileManager.default.createDirectory(atPath: home + "/" + relative, withIntermediateDirectories: true)
    }

    private func deepFile(_ relative: String, bytes: Int64 = 7, days: Int = 0) throws {
        let path = home + "/" + relative
        try Data("fixture".utf8).write(to: URL(fileURLWithPath: path))
        if bytes != 7 { XCTAssertEqual(truncate(path, bytes), 0) }
        if days > 0 {
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -Double(days * 86400))], ofItemAtPath: path)
        }
    }

    func testDeepLegacySummaryAndProjectMarkers() throws {
        for folder in ["Library/Application Support/Editor", "Downloads/sub", "Code/rust/target/debug", "Code/plain/target",
                       "Code/java/target", "Code/android/build", "Code/plain/build", "Code/nested/project/node_modules/.build"] {
            try deepFolder(folder)
        }
        for marker in ["rust/Cargo.toml", "java/pom.xml", "android/build.gradle.kts"] { try deepFile("Code/" + marker) }
        try deepFile("Downloads/old", days: 92)
        try deepFile("Downloads/sub/older", days: 120)
        try deepFile("Downloads/sub/large", bytes: 1_073_741_825)
        try deepFile("Downloads/threshold", bytes: 1_073_741_824)
        let run = try makeRun(["update", "--deep", "--only", "check.sizes", "--json"])
        run.out.json = true
        run.out.body = FileHandle.nullDevice
        Checks.deep(run)

        let items = run.out.items
        XCTAssertTrue(items.allSatisfy { $0.section == "Deep scan" })
        XCTAssertEqual(items.first?.text, "Largest folders in your home:")
        XCTAssertTrue(items.first?.details.contains { $0.hasSuffix("  ~/Code") } == true)
        XCTAssertTrue(items.contains { $0.text.hasPrefix("Largest folders in Application Support") && $0.details.first?.hasSuffix("  Editor") == true })
        XCTAssertTrue(items.contains { $0.text.hasPrefix("Downloads older than 90 days: 1 items,") })
        let large = try XCTUnwrap(items.first { $0.text == "Files over 1 GB in Downloads:" })
        XCTAssertEqual(large.details.count, 1)
        XCTAssertTrue(try XCTUnwrap(large.details.first).hasSuffix("  ~/Downloads/sub/large"))
        let artifacts = try XCTUnwrap(items.first { $0.text.hasPrefix("Project build artifacts") })
        XCTAssertEqual(artifacts.details.count, 4)
        for path in ["rust/target", "java/target", "android/build", "nested/project/node_modules"] {
            XCTAssertTrue(artifacts.details.contains { $0.hasSuffix("  ~/Code/" + path) }, path)
        }
    }

    func testDeepStorageKeepsPathsAndStaysOutOfCleanup() throws {
        let name = " a\t\n雪\"\\ "
        try deepFolder("Downloads")
        try deepFile("Downloads/" + name, days: 100)
        try deepFolder("Code/" + name + "/Pods")
        try deepFile("Code/" + name + "/Pods/object")
        try deepFile(".hidden")
        try deepFolder("Library/Application Support")
        try deepFile("Library/Application Support/" + name)
        try deepFile("Library/Application Support/.hidden")

        var plain: NSDictionary?
        for flags in [[], ["--events"]] {
            let run = try makeRun(["check", "--deep", "--json"] + flags)
            if !flags.isEmpty { run.events = Events(fd: -1) }
            Checks.deep(run)
            let report = try XCTUnwrap(run.storage)
            XCTAssertFalse(report.incomplete)
            XCTAssertEqual(report.groups.map(\.group), ["home", "application_support", "old_downloads", "large_files", "project_artifacts"])
            XCTAssertTrue(report.groups[0].items.contains { $0.path == home + "/.hidden" })
            XCTAssertEqual(report.groups[1].items.map(\.path), [home + "/Library/Application Support/" + name])
            XCTAssertEqual(report.groups[4].items.map(\.path), [home + "/Code/" + name + "/Pods"])
            XCTAssertEqual(report.groups[4].logicalBytes, 7)
            let output = try object(Summary.json(run, freeAfter: 0, newer: "", seconds: 0))
            let storage = try XCTUnwrap(output["storage"] as? NSDictionary)
            if let plain { XCTAssertEqual(storage, plain) } else { plain = storage }
            let groups = try XCTUnwrap(storage["groups"] as? [[String: Any]])
            let downloads = try XCTUnwrap(groups[2]["items"] as? [[String: Any]])
            XCTAssertEqual(downloads.compactMap { $0["path"] as? String }, [home + "/Downloads/" + name])
            XCTAssertTrue(run.candidates.list.isEmpty)
            XCTAssertTrue(run.outcomes.isEmpty)
            XCTAssertEqual(run.potAuto + run.potMore + run.potTrash, 0)
        }
    }

    func testDeepCapsKeepTotalsAndFirstLargeMatches() throws {
        try deepFolder("Downloads")
        let largeSize: Int64 = 1_073_741_825
        for index in 1...13 {
            try deepFile("home-\(index)")
            try deepFolder("Library/Application Support/app-\(index)")
            try deepFolder("Code/\(index)/.build")
            try deepFile("Code/\(index)/.build/member")
            try deepFile("Downloads/\(index)", bytes: largeSize + Int64(index), days: 95)
        }
        let run = try makeRun(["--deep"])
        Checks.deep(run)
        let groups = try XCTUnwrap(run.storage?.groups)
        XCTAssertEqual(groups.map { $0.items.count }, [12, 10, 13, 10, 8])
        XCTAssertEqual(groups.map(\.truncated), [true, true, false, true, true])
        XCTAssertEqual(groups[4].logicalBytes, 13 * 7)
        XCTAssertEqual(groups[3].logicalBytes, 13 * largeSize + 91)
        XCTAssertEqual(groups[3].items.map(\.path), Array(groups[2].items.prefix(10)).map(\.path))
        XCTAssertEqual(groups[3].allocatedBytes, groups[2].allocatedBytes)
        XCTAssertEqual(groups[0].logicalBytes, 26 * 7 + groups[2].logicalBytes)
    }

    func testDeepExclusionsPruneTotalsAndProjectReports() throws {
        try deepFolder("Code/private/node_modules")
        try deepFile("Code/private/node_modules/secret")
        try deepFolder("Code/private2/Pods")
        try deepFile("Code/private2/Pods/visible")
        try deepFolder("Downloads")
        try deepFile("Downloads/secret", days: 100)
        let run = try makeRun(["deep", "--json"])
        run.out.json = true
        run.out.body = FileHandle.nullDevice
        let exclusions = try ScanExclusions(paths: [home + "/Downloads", home + "/Code/private"])
        Checks.deep(run, exclusions: exclusions)
        let report = try XCTUnwrap(run.storage)
        XCTAssertFalse(report.incomplete)
        XCTAssertEqual(report.groups[0].logicalBytes, 7)
        XCTAssertFalse(report.groups[0].items.contains { $0.path == home + "/Downloads" })
        XCTAssertTrue(report.groups[2].items.isEmpty)
        XCTAssertEqual(report.groups[4].items.map(\.path), [home + "/Code/private2/Pods"])
        XCTAssertFalse(report.json.contains("/Code/private/"))
        XCTAssertFalse(run.out.items.flatMap(\.details).contains { $0.contains("/Code/private/") })

        let excluded = try makeRun(["--deep"])
        Checks.deep(excluded, exclusions: try ScanExclusions(paths: [home]))
        XCTAssertTrue(try XCTUnwrap(excluded.storage).groups.allSatisfy { !$0.incomplete && $0.items.isEmpty && $0.logicalBytes == 0 })
    }

    func testDeepNestedAndRepeatedRootsShareMeasurements() throws {
        let external = home + "-external"
        try FileManager.default.createDirectory(atPath: external + "/app/.dart_tool", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: external) }
        try deepFolder(".config/macup")
        try "project_dirs = ~/Code, ~/Code, ~/Code/sub, ~/Downloads, \(external), \(external)/app\n"
            .write(toFile: home + "/.config/macup/config", atomically: true, encoding: .utf8)
        try deepFolder("Code/sub/one/two/three/four/five/.venv")
        try deepFolder("Code/sub/one/two/three/four/five/six/.next")
        try deepFolder("Downloads/app/node_modules/Pods")
        try deepFile("Downloads/app/node_modules/Pods/large", bytes: 1_073_741_825)
        let run = try makeRun(["--deep"])
        Checks.deep(run)
        let report = try XCTUnwrap(run.storage)
        XCTAssertFalse(report.incomplete)
        XCTAssertEqual(report.groups[3].items.map(\.path), [home + "/Downloads/app/node_modules/Pods/large"])
        let artifacts = report.groups[4]
        XCTAssertEqual(artifacts.items.count, 3)
        XCTAssertEqual(Set(artifacts.items.map(\.path)), [home + "/Code/sub/one/two/three/four/five/.venv",
                                                        home + "/Downloads/app/node_modules", external + "/app/.dart_tool"])
        XCTAssertEqual(artifacts.logicalBytes, 1_073_741_825)
    }

    func testDeepSkipsLinkedMarkersAndLinkedDownloads() throws {
        try deepFolder("Code/plain/target")
        try deepFile("Code/manifest", days: 100)
        try FileManager.default.createSymbolicLink(atPath: home + "/Code/plain/Cargo.toml", withDestinationPath: "../manifest")
        try FileManager.default.createSymbolicLink(atPath: home + "/Downloads", withDestinationPath: "Code")
        let run = try makeRun(["--deep"])
        Checks.deep(run)
        let report = try XCTUnwrap(run.storage)
        XCTAssertTrue(report.groups[2].items.isEmpty)
        XCTAssertTrue(report.groups[4].items.isEmpty)
    }

    func testDeepMatchesConfiguredProjectRootOnCaseInsensitiveVolumes() throws {
        try deepFolder("Work/app/.build")
        try XCTSkipUnless(Run.isDirectory(home + "/work"), "case-sensitive volume")
        let run = try makeRun(["--deep"])
        Checks.deep(run)
        let report = try XCTUnwrap(run.storage)
        XCTAssertEqual(report.groups[4].items.map(\.path), [home + "/Work/app/.build"])
    }

    func testDeepEmptyAndDeniedAreDistinctAndOrdinaryChecksDoNoWork() throws {
        try FileManager.default.removeItem(atPath: home + "/bin")
        let empty = try makeRun(["--deep"])
        Checks.deep(empty)
        XCTAssertTrue(try XCTUnwrap(empty.storage).groups.allSatisfy { !$0.incomplete && $0.items.isEmpty })
        try deepFolder("Downloads")
        try deepFile("Downloads/secret", days: 100)
        XCTAssertEqual(chmod(home + "/Downloads", 0), 0)
        defer { chmod(home + "/Downloads", 0o700) }
        let ordinary = try makeRun(["check", "--json"])
        ordinary.out.json = true
        Checks.deep(ordinary)
        XCTAssertNil(ordinary.storage)
        XCTAssertTrue(ordinary.out.items.isEmpty)
        XCTAssertEqual(ordinary.out.errors, 0)
        try XCTSkipIf(geteuid() == 0, "root can read the denied directory")
        let denied = try makeRun(["--deep", "--events"])
        denied.out.json = true
        Checks.deep(denied)
        let partial = try XCTUnwrap(denied.storage)
        XCTAssertTrue(partial.incomplete)
        XCTAssertTrue(partial.groups[0].incomplete)
        XCTAssertTrue(partial.groups[2].incomplete)
        XCTAssertTrue(partial.groups[3].incomplete)
        XCTAssertEqual(denied.out.errors, 1)
        XCTAssertTrue(denied.out.items.contains { $0.kind == "fail" && $0.text.contains("incomplete") })
        let output = try object(Summary.json(denied, freeAfter: 0, newer: "", seconds: 0))
        XCTAssertEqual(output["failed_steps"] as? Int, 1)
    }
}
