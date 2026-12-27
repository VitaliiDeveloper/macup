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

    private func projectDirectories(_ folders: String) throws {
        try deepFolder(".config/macup")
        try "project_dirs = \(folders)\n".write(toFile: home + "/.config/macup/config", atomically: true, encoding: .utf8)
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

    func testDeepMeasuresOpaqueLocalPackages() throws {
        let contents = "Applications/Editor.app/Contents"
        let helper = contents + "/Helper.app"
        let support = "Library/Application Support/Library.app"
        let artifact = "Code/project/node_modules"
        for folder in [helper, contents + "/private", support, artifact + "/Electron.app",
                       "Code/Other.app/Pods", "Downloads/Installer.app"] {
            try deepFolder(folder)
        }
        let payload = home + "/" + helper + "/payload"
        try Data(repeating: 42, count: 8 << 20).write(to: URL(fileURLWithPath: payload))
        XCTAssertEqual(link(payload, home + "/" + contents + "/copy"), 0)
        try deepFile(contents + "/private/secret")
        try deepFile(contents + "/.remote.icloud")
        try deepFile(support + "/data")
        try deepFile(artifact + "/Electron.app/binary")
        try deepFile("Code/Other.app/Pods/hidden")
        try deepFile("Downloads/Installer.app/large", bytes: 1_073_741_825)
        let installer = home + "/Downloads/Installer.app"
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -95 * 86400)], ofItemAtPath: installer)
        XCTAssertEqual(symlink(home + "/" + support, home + "/" + contents + "/link"), 0)

        let run = try makeRun(["--deep", "--json"])
        run.out.json = true
        run.out.body = FileHandle.nullDevice
        Checks.deep(run, exclusions: try ScanExclusions(paths: [home + "/" + contents + "/private"]))
        let report = try XCTUnwrap(run.storage)
        XCTAssertFalse(report.incomplete)
        let applications = try XCTUnwrap(report.groups[0].items.first { $0.path == home + "/Applications" })
        XCTAssertEqual(applications.logicalBytes, 8 << 20)
        var metadata = stat()
        XCTAssertEqual(lstat(payload, &metadata), 0)
        XCTAssertGreaterThan(metadata.st_blocks, 0)
        XCTAssertGreaterThanOrEqual(applications.allocatedBytes, metadata.st_blocks * 512)
        XCTAssertEqual(report.groups[1].items.map(\.path), [home + "/" + support])
        XCTAssertEqual(report.groups[1].logicalBytes, 7)
        XCTAssertEqual(report.groups[2].items.map(\.path), [installer])
        XCTAssertEqual(report.groups[2].logicalBytes, 1_073_741_825)
        XCTAssertTrue(report.groups[3].items.isEmpty)
        XCTAssertEqual(report.groups[4].items.map(\.path), [home + "/" + artifact])
        XCTAssertEqual(report.groups[4].logicalBytes, 7)
        XCTAssertFalse(report.json.contains(".app/"))
        let details = run.out.items.flatMap(\.details)
        XCTAssertTrue(details.contains { $0.hasSuffix("  ~/Applications") })
        XCTAssertFalse(details.contains { $0.contains(".app/") })
        XCTAssertNil(try object(report.json)["skipped_packages"])
        XCTAssertEqual(try object(report.json)["skipped_cloud_items"] as? Bool, true)
        XCTAssertTrue(run.out.items.contains { $0.text.contains("cloud") })
    }

    func testDeepDoesNotPrintConfiguredRootsInsidePackages() throws {
        try deepFolder("Code/Editor.app/Contents/Pods")
        try projectDirectories("~/Code/Editor.app/Contents")
        let run = try makeRun(["--deep", "--json"])
        run.out.json = true
        Checks.deep(run)
        let artifacts = try XCTUnwrap(run.storage?.groups.last)
        XCTAssertTrue(artifacts.items.isEmpty)
        XCTAssertFalse(run.out.items.contains { $0.text.contains(".app/Contents") })
    }

    func testDeepStorageKeepsPathsAndStaysOutOfCleanup() throws {
        let name = " a\t\n雪\"\\ "
        try deepFolder("Downloads")
        try deepFile("Downloads/" + name, days: 100)
        try deepFile("Downloads/.remote.icloud")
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
            XCTAssertEqual(storage["skipped_cloud_items"] as? Bool, true)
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
        try projectDirectories("~/Code, ~/Code, ~/Code/sub, ~/Downloads, \(external), \(external)/app")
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
        try deepFolder("Library")
        try FileManager.default.createSymbolicLink(atPath: home + "/Library/Application Support", withDestinationPath: "../Code")
        let run = try makeRun(["--deep"])
        Checks.deep(run)
        let report = try XCTUnwrap(run.storage)
        XCTAssertFalse(report.incomplete)
        XCTAssertTrue(report.groups[1].items.isEmpty)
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

    func testDeepDetectsLateProjectRootsAndRespectsExclusions() throws {
        try XCTSkipIf(geteuid() == 0, "root can read the denied directory")
        try projectDirectories("~/ZZZ/Code")
        try deepFolder("ZZZ")
        try deepFolder("staged/Pods")
        try deepFile("staged/Pods/file")
        try deepFolder("staged/denied")
        let staged = home + "/staged"
        let project = home + "/ZZZ/Code"
        XCTAssertEqual(chmod(staged + "/denied", 0o100), 0)
        defer { chmod(staged + "/denied", 0o700) }
        for excluded in [false, true] {
            let run = try makeRun(["--deep"])
            let exclusions = try ScanExclusions(paths: excluded ? [home + "/ZZZ"] : [])
            Checks.deep(run, exclusions: exclusions) { XCTAssertEqual(rename(staged, project), 0) }
            defer { XCTAssertEqual(rename(project, staged), 0) }
            let report = try XCTUnwrap(run.storage)
            XCTAssertEqual(report.groups.filter(\.incomplete).map(\.group), excluded ? [] : ["home", "project_artifacts"])
            XCTAssertEqual(run.out.errors, excluded ? 0 : 1)
            XCTAssertFalse(report.json.contains("denied"))
        }
    }

    func testDeepRechecksPhysicalNamesAfterTheWalk() throws {
        try projectDirectories("~/ZZZ/Code")
        try deepFolder("ZZZ/Code/Pods")
        try deepFolder("Library/Application Support/Editor")
        try deepFolder("Downloads")
        for (folder, expected) in [
            ("ZZZ/Code", ["home", "project_artifacts"]),
            ("Library/Application Support", ["home", "application_support"]),
            ("Downloads", ["home", "old_downloads", "large_files"])
        ] {
            let source = home + "/" + folder
            let renamed = Measure.parent(source) + "/" + SafePaths.lastName(source).lowercased()
            let run = try makeRun(["--deep"])
            Checks.deep(run) { XCTAssertEqual(rename(source, renamed), 0) }
            defer { XCTAssertEqual(rename(renamed, source), 0) }
            XCTAssertEqual(try XCTUnwrap(run.storage).groups.filter(\.incomplete).map(\.group), expected)
            XCTAssertEqual(run.out.errors, 1)
        }
    }

    func testDeepMissingAndRemovedRootsOnlyAffectTheirScopes() throws {
        let external = home + "-external"
        try projectDirectories(external)
        try deepFolder("Library")
        for (path, expected) in [
            (external, ["project_artifacts"]),
            (home + "/Library/Application Support", ["home", "application_support"]),
            (home + "/Downloads", ["home", "old_downloads", "large_files"])
        ] {
            let created = try makeRun(["--deep"])
            Checks.deep(created) { XCTAssertEqual(mkdir(path, 0o700), 0) }
            XCTAssertEqual(try XCTUnwrap(created.storage).groups.filter(\.incomplete).map(\.group), expected)
            let removed = try makeRun(["--deep"])
            Checks.deep(removed) { XCTAssertEqual(rmdir(path), 0) }
            XCTAssertEqual(try XCTUnwrap(removed.storage).groups.filter(\.incomplete).map(\.group), expected)
        }
    }

    func testDeepDeniedSubtreesOnlyAffectOverlappingGroups() throws {
        try XCTSkipIf(geteuid() == 0, "root can read the denied directory")
        try projectDirectories("~/Code, ~/Downloads/Workspace, ~/Shared/Projects")
        for folder in ["Code/repo/Pods", "Shared/Projects", "Downloads/Workspace", "Downloads/Busy",
                       "Library/Application Support/Editor", "Library/Caches/Busy", "Downloads2", "Code2",
                       "Library/Application Support2"] {
            try deepFolder(folder)
        }
        try deepFile("Downloads/archive", bytes: 1_073_741_825, days: 95)
        try deepFile("Library/Application Support/Editor/settings")
        try deepFile("Code/repo/Pods/output")
        let all = ["home", "application_support", "old_downloads", "large_files", "project_artifacts"]
        for (folder, expected) in [
            ("Library/Caches/Busy", ["home"]),
            ("Downloads2", ["home"]),
            ("Code2", ["home"]),
            ("Library/Application Support2", ["home"]),
            ("Library/Application Support/Editor", ["home", "application_support"]),
            ("Library", ["home", "application_support"]),
            ("Code/repo", ["home", "project_artifacts"]),
            ("Shared", ["home", "project_artifacts"]),
            ("Downloads/Busy", ["home", "old_downloads", "large_files"]),
            ("Downloads", ["home", "old_downloads", "large_files", "project_artifacts"]),
            ("", all)
        ] {
            let run = try makeRun(["--deep"])
            let blocked = home + "/" + folder
            XCTAssertEqual(chmod(blocked, 0), 0)
            defer { XCTAssertEqual(chmod(blocked, 0o700), 0) }
            Checks.deep(run)
            let report = try XCTUnwrap(run.storage)
            XCTAssertEqual(run.out.errors, 1)
            XCTAssertTrue(report.incomplete)
            XCTAssertEqual(report.groups.filter(\.incomplete).map(\.group), expected, folder)
            if folder == "Library/Caches/Busy" {
                XCTAssertEqual(report.groups.dropFirst().map(\.logicalBytes), [7, 1_073_741_825, 1_073_741_825, 7])
                XCTAssertFalse(report.json.contains("Busy"))
            }
        }
    }

    func testDeepExcludedDenialsDoNotAffectOtherFailures() throws {
        try XCTSkipIf(geteuid() == 0, "root can read the denied directory")
        try projectDirectories("~/Shared/Projects, ~/Alias, ~/Missing")
        XCTAssertEqual(symlink("Shared", home + "/Alias"), 0)
        XCTAssertEqual(symlink("Shared", home + "/Downloads"), 0)
        for folder in ["Library/Application Support", "Shared/Projects", "Other"] {
            try deepFolder(folder)
            let path = home + "/" + folder
            XCTAssertEqual(chmod(path, 0), 0)
            addTeardownBlock { XCTAssertEqual(chmod(path, 0o700), 0) }
        }
        let run = try makeRun(["--deep"])
        Checks.deep(run, exclusions: try ScanExclusions(paths: [home + "/Library", home + "/Shared"]))
        XCTAssertEqual(try XCTUnwrap(run.storage).groups.filter(\.incomplete).map(\.group), ["home"])
    }

    func testDeepDeniedFoldersWithDifferentCase() throws {
        try XCTSkipIf(geteuid() == 0, "root can read the denied directory")
        try deepFolder("downloads")
        try deepFolder("Work/project")
        try XCTSkipUnless(Run.isDirectory(home + "/Downloads"), "case-sensitive volume")
        for folder in ["downloads", "Work"] {
            XCTAssertEqual(chmod(home + "/" + folder, 0), 0)
            defer { chmod(home + "/" + folder, 0o700) }
            let run = try makeRun(["--deep"])
            Checks.deep(run, exclusions: try ScanExclusions(paths: [home + "/bin"]))
            let expected = folder == "downloads" ? ["home", "old_downloads", "large_files"] : ["home", "project_artifacts"]
            XCTAssertEqual(try XCTUnwrap(run.storage).groups.filter(\.incomplete).map(\.group), expected)
        }
    }

    func testDeepDeniedExternalAncestorOnlyFailsProjectsUnlessExcluded() throws {
        try XCTSkipIf(geteuid() == 0, "root can search the denied directory")
        let external = home + "-external"
        try FileManager.default.createDirectory(atPath: external + "/app/Pods", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: external) }
        try projectDirectories(external + "/app")
        let excluded = try ScanExclusions(paths: [external])
        XCTAssertEqual(chmod(external, 0), 0)
        defer { XCTAssertEqual(chmod(external, 0o700), 0) }
        for paths in [[], [home + "/bin"]] {
            let run = try makeRun(["check", "--deep", "--json"])
            run.out.json = true
            XCTAssertTrue(run.safePaths.projectRoots().isEmpty)
            Checks.deep(run, exclusions: try ScanExclusions(paths: paths))
            let report = try XCTUnwrap(run.storage)
            XCTAssertTrue(report.incomplete)
            XCTAssertEqual(report.groups.filter(\.incomplete).map(\.group), ["project_artifacts"])
            XCTAssertEqual(run.out.errors, 1)
            XCTAssertFalse(run.out.items.contains { $0.text.hasPrefix("No project folders") })
        }
        let run = try makeRun(["--deep"])
        Checks.deep(run, exclusions: excluded)
        XCTAssertFalse(try XCTUnwrap(run.storage).incomplete)
    }

    func testDeepUsesPhysicalDownloadsAndApplicationSupportNames() throws {
        try deepFolder("downloads")
        try deepFolder("Library/application support")
        try XCTSkipUnless(Run.isDirectory(home + "/Downloads"), "case-sensitive volume")
        try deepFile("downloads/Archive", bytes: 1_073_741_825, days: 95)
        try deepFile("Library/application support/Editor")
        let run = try makeRun(["--deep"])
        Checks.deep(run)
        let groups = try XCTUnwrap(run.storage?.groups)
        XCTAssertEqual(groups[1].scope, home + "/Library/application support")
        XCTAssertEqual(groups[1].items.map(\.path), [home + "/Library/application support/Editor"])
        for group in [groups[2], groups[3]] {
            XCTAssertEqual(group.scope, home + "/downloads")
            XCTAssertEqual(group.items.map(\.path), [home + "/downloads/Archive"])
        }
    }

    func testDeepIncludesAnExternalArtifactRootOnce() throws {
        let external = home + "-external", pods = external + "/Pods"
        try FileManager.default.createDirectory(atPath: pods + "/.build", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: external) }
        try Data("fixture".utf8).write(to: URL(fileURLWithPath: pods + "/.build/body"))
        XCTAssertEqual(link(pods + "/.build/body", pods + "/copy"), 0)
        try projectDirectories("\(pods), \(pods)/.build, \(pods)")
        let run = try makeRun(["--deep"])
        Checks.deep(run)
        let artifacts = try XCTUnwrap(run.storage?.groups.last)
        XCTAssertFalse(artifacts.incomplete)
        XCTAssertEqual(artifacts.items.map(\.path), [pods])
        XCTAssertEqual(artifacts.logicalBytes, 7)
    }

    func testDeepCountsLinkedArtifactsOnceAcrossScopes() throws {
        let external = home + "-external"
        try FileManager.default.createDirectory(atPath: external + "/repo/Pods", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: external) }
        try projectDirectories("~/ZZZ, \(external)")
        try deepFolder("ZZZ/repo/Pods")
        try deepFile("ZZZ/repo/Pods/body")
        XCTAssertEqual(link(home + "/ZZZ/repo/Pods/body", external + "/repo/Pods/body"), 0)
        let run = try makeRun(["--deep"])
        Checks.deep(run)
        let artifacts = try XCTUnwrap(run.storage?.groups.last)
        XCTAssertEqual(artifacts.items.count, 2)
        XCTAssertEqual(artifacts.logicalBytes, 7)
        XCTAssertEqual(artifacts.items.map(\.logicalBytes).sorted(), [0, 7])
        var allocated: Int64 = 0
        for path in [home + "/ZZZ/repo/Pods", external + "/repo/Pods", external + "/repo/Pods/body"] {
            var info = stat()
            XCTAssertEqual(lstat(path, &info), 0)
            allocated += info.st_blocks * 512
        }
        XCTAssertEqual(artifacts.allocatedBytes, allocated)
    }

    func testDeepHardLinksCountAtFirstMatchInEachGroup() throws {
        let size: Int64 = 1_073_741_825
        try deepFile("AAA", bytes: size, days: 95)
        for folder in ["Downloads", "Library/Application Support/Editor", "Code/repo/Pods"] {
            try deepFolder(folder)
            for name in ["Archive", "copy"] {
                XCTAssertEqual(link(home + "/AAA", home + "/" + folder + "/" + name), 0)
            }
        }
        let run = try makeRun(["--deep"])
        Checks.deep(run)
        let groups = try XCTUnwrap(run.storage?.groups)
        XCTAssertEqual(groups.map(\.logicalBytes), Array(repeating: size, count: 5))
        for group in groups.dropFirst() {
            XCTAssertEqual(group.items.count, 1, group.group)
            XCTAssertEqual(group.items.first?.logicalBytes, size, group.group)
        }
        XCTAssertTrue(groups[2].items.first?.path.hasPrefix(home + "/Downloads/") == true)
        XCTAssertEqual(groups[2].items.first?.path, groups[3].items.first?.path)
    }

    func testDeepOldDirectoryIncludesLinkedContentsOnce() throws {
        try deepFolder("Downloads/first/inside")
        try deepFolder("Downloads/second")
        try deepFile("Downloads/second/file")
        for name in ["file", "copy"] {
            XCTAssertEqual(link(home + "/Downloads/second/file", home + "/Downloads/first/inside/" + name), 0)
        }
        let folders = [home + "/Downloads/first", home + "/Downloads/second"]
        for selected in folders {
            for folder in folders {
                let modified = folder == selected ? Date(timeIntervalSinceNow: -95 * 86400) : Date()
                try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: folder)
            }
            let run = try makeRun(["--deep"])
            Checks.deep(run)
            let old = try XCTUnwrap(run.storage?.groups[2])
            XCTAssertEqual(old.items.map(\.path), [selected])
            XCTAssertEqual(old.logicalBytes, 7)
        }
    }

    func testDeepOldDownloadsRequireNinetyOneWholeDays() throws {
        try deepFolder("Downloads")
        for age in [90.01, 90.5, 91.0] {
            let name = "Downloads/\(age)"
            try deepFile(name)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age * 86400)], ofItemAtPath: home + "/" + name)
        }
        let run = try makeRun(["--deep"])
        Checks.deep(run)
        let old = try XCTUnwrap(run.storage?.groups[2])
        XCTAssertEqual(old.items.map(\.path), [home + "/Downloads/91.0"])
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
