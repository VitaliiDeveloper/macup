@testable import MacupCore
import XCTest

final class StorageAppsTests: AIChatsTestCase {
    private var apps: StorageApps!
    private var service: ReviewedTrash!
    private var root: String { home + "/Apps" }
    private var app: String { root + "/One App.app" }
    private var cache: String { home + "/Library/Caches/com.example.one" }
    private var settings: String { home + "/Library/Preferences/com.example.one.plist" }
    private var document: String { app + "/Contents/Resources/nested/file" }

    override func setUpWithError() throws {
        try super.setUpWithError()
        let physical = try XCTUnwrap(realpath(home, nil))
        defer { free(physical) }
        home = String(cString: physical)
        let env = try Env(["HOME": home, "MACUP_PATH": "keep", "PATH": home + "/bin",
                           "MACUP_APPS": root, "MACUP_SYSLIB": home + "/SystemLibrary"])
        apps = StorageApps(shell: Shell(env: env))
        service = ReviewedTrash(env: env)
        folder(".Trash")
        write("bin/ps", "#!/bin/sh\nprintf '/sbin/launchd\\n'\n/bin/cat \"$HOME/processes\"\n")
        XCTAssertEqual(chmod(home + "/bin/ps", 0o700), 0)
        write("processes", "")
        try install(app, id: "com.example.one")
        write(document, "original")
        write(cache + "/nested/data", "original")
        write(settings)
    }

    private func install(_ path: String, id: String, privileged: Bool = false, program: String = "Example") throws {
        let executable = path + "/Contents/MacOS/" + program
        write(executable)
        XCTAssertEqual(chmod(executable, 0o700), 0)
        var info: [String: Any] = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL", "CFBundleExecutable": program]
        if privileged { info["SMPrivilegedExecutables"] = ["org.other.helper": "requirement"] }
        let bytes = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
        try bytes.write(to: URL(fileURLWithPath: path + "/Contents/Info.plist"))
    }

    private func consume(_ selection: ReviewedTrash.Selection) -> ReviewedTrash.Outcome {
        service.consume(selection.token, validateApp: apps.validate)
    }

    func testReadOnlyInventoryKeepsVendorAndSharedNamesOutOfSelections() throws {
        let sibling = root + "/Two.app"
        try install(sibling, id: "com.example.two")
        let vendor = home + "/Library/Application Support/Example"
        let group = home + "/Library/Group Containers/group.com.example.shared"
        let team = home + "/Library/Group Containers/ABCDE12345.com.example.suite"
        let other = home + "/Library/Caches/com.example.two"
        for path in [vendor, group, team, other] { write(path + "/data") }
        let report = apps.inventory()
        XCTAssertFalse(report.incomplete)
        XCTAssertEqual(report.apps.map(\.path), [app, sibling])
        let first = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(first.vendor, "com.example")
        XCTAssertEqual(first.running, false)
        XCTAssertEqual(first.related.filter(\.selectable).map(\.path), [cache, settings])
        XCTAssertFalse(first.related.contains { $0.path == other })
        XCTAssertEqual(first.related.filter { $0.kind == .shared }.map(\.path), [team, group])
        XCTAssertTrue(first.related.contains { $0.path == vendor && $0.kind == .vendor })
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try report.json().utf8)) as? [String: Any])
        XCTAssertEqual((json["apps"] as? [[String: Any]])?.first?["path"] as? String, app)
        XCTAssertEqual((json["apps"] as? [[String: Any]])?.first?["bundle_id"] as? String, "com.example.one")
        XCTAssertNil(json["selections"])
        XCTAssertNil(json["incomplete_reason"])
        XCTAssertNil(json["incomplete_path"])
        let text = report.text(I18n(lang: .uk, translations: ["Shared container": ["uk": "SHARED"]]))
        XCTAssertTrue(text.contains("SHARED"))
        XCTAssertTrue(text.contains(sibling))
        XCTAssertFalse(exists(service.env.stateDir))
        for path in [vendor, group, team, other, cache + "/nested", home + "/Documents", app] {
            XCTAssertThrowsError(try apps.review(app: app, related: [path]))
        }
        let selections = try apps.review(app: app)
        XCTAssertEqual(selections.map(\.path), [app])
        XCTAssertEqual(consume(selections[0]).result, "trashed")
        for path in [sibling, vendor, group, team, other, cache, settings] { XCTAssertTrue(exists(path)) }
        XCTAssertEqual(rename(home + "/.Trash/One App.app", app), 0)
        XCTAssertTrue(exists(document))
    }

    func testExplicitItemsGoFirstAndEachOutcomeIsIndependent() throws {
        let selections = try apps.review(app: app, related: [cache, settings])
        XCTAssertEqual(selections.map(\.path), [cache, settings, app])
        write(settings, "changed")
        let results = selections.map(consume)
        XCTAssertEqual(results.map(\.result), ["trashed", "refused", "trashed"])
        XCTAssertEqual(results[1].reason, "changed")
        XCTAssertEqual(results[0].destination, home + "/.Trash/com.example.one")
        XCTAssertTrue(exists(settings))
        XCTAssertFalse(exists(app))
        XCTAssertTrue(exists(home + "/.Trash/com.example.one/nested/data"))
    }

    func testBundleAttributeChangeRequiresFreshReview() throws {
        try checkAttributeChange(on: app, reason: "changed")
    }

    func testExecutableAttributeChangeRequiresFreshReview() throws {
        try checkAttributeChange(on: app + "/Contents/MacOS/Example", reason: "app_refused")
    }

    private func checkAttributeChange(on path: String, reason: String) throws {
        let selection = try apps.review(app: app)[0]
        XCTAssertEqual(setxattr(path, "com.example.macup", "x", 1, 0, XATTR_NOFOLLOW), 0)
        let outcome = consume(selection)
        XCTAssertEqual(outcome.result, "refused")
        XCTAssertEqual(outcome.reason, reason)
        XCTAssertTrue(exists(app))
        let fresh = try apps.review(app: app)[0]
        XCTAssertEqual(consume(fresh).result, "trashed")
        XCTAssertFalse(exists(app))
        XCTAssertTrue(exists(home + "/.Trash/One App.app"))
    }

    func testNumberedDestinationsPreserveTheBundleAndRelatedData() throws {
        let trash = home + "/.Trash/"
        let selections = try apps.review(app: app, related: [cache, settings])
        write(".Trash/com.example.one/keep", "old cache")
        write(".Trash/com.example.one.plist", "old settings")
        write(".Trash/One App.app/keep", "old app")
        let results = selections.map(consume)
        XCTAssertEqual(results.map(\.result), ["trashed", "trashed", "trashed"])
        let names = ["com.example.one 2", "com.example.one 2.plist", "One App 2.app"]
        for (outcome, name) in zip(results, names) {
            XCTAssertEqual(outcome.destination, trash + name)
            XCTAssertEqual(renameatx_np(AT_FDCWD, trash + name, AT_FDCWD, outcome.path, UInt32(RENAME_EXCL)), 0)
        }
        XCTAssertTrue(exists(document))
        XCTAssertTrue(exists(cache + "/nested/data"))
        XCTAssertTrue(exists(settings))
        XCTAssertEqual(try String(contentsOfFile: trash + "com.example.one/keep", encoding: .utf8), "old cache")
        XCTAssertEqual(try String(contentsOfFile: trash + "com.example.one.plist", encoding: .utf8), "old settings")
        XCTAssertEqual(try String(contentsOfFile: trash + "One App.app/keep", encoding: .utf8), "old app")
    }

    func testDuplicateAndParentIdentifiersCannotClaimData() throws {
        let selection = try apps.review(app: app, related: [cache])[0]
        try install(root + "/Copy.app", id: "com.example.ONE")
        XCTAssertThrowsError(try apps.review(app: app, related: [cache]))
        XCTAssertEqual(consume(selection).reason, "app_refused")
        try install(root + "/Copy.app", id: "com.example.one.helper")
        XCTAssertThrowsError(try apps.review(app: app, related: [cache]))
        try install(root + "/Copy.app", id: "ABCDE12345.com.example.one")
        XCTAssertThrowsError(try apps.review(app: app, related: [cache]))
        try install(root + "/Copy.app", id: "com.example")
        XCTAssertThrowsError(try apps.review(app: app, related: [cache]))
        XCTAssertTrue(exists(cache))
    }

    func testNestedClientInvalidatesOnlyRelatedSelections() throws {
        let host = root + "/Host.app"
        try install(host, id: "org.test.host", program: "Host")
        try checkCompetingClient(host + "/Contents/Library/LoginItems/Helper.app")
    }

    func testDeepClientInvalidatesOnlyRelatedSelections() throws {
        try checkCompetingClient(root + "/Vendor/Suite/Tools/Copy.app")
    }

    private func checkCompetingClient(_ path: String) throws {
        let selections = try apps.review(app: app, related: [cache, settings])
        try install(path, id: "com.example.one", program: "Helper")
        write("processes", path + "/Contents/MacOS/Helper\n")
        let report = apps.inventory()
        XCTAssertFalse(report.incomplete)
        let owner = try XCTUnwrap(report.apps.first { $0.path == app })
        XCTAssertEqual(owner.running, false)
        XCTAssertFalse(owner.related.contains(where: \.selectable))
        XCTAssertThrowsError(try apps.review(app: app, related: [cache]))
        for selection in selections.dropLast() {
            XCTAssertEqual(consume(selection).reason, "app_refused")
            XCTAssertTrue(exists(selection.path))
        }
        XCTAssertEqual(consume(try XCTUnwrap(selections.last)).result, "trashed")
        XCTAssertTrue(exists(path))
    }

    func testFlatExtensionsAndEmbeddedServicesCanShareAppData() throws {
        let host = root + "/Host.app"
        try install(host, id: "org.test.host")
        for name in ["PlugIns/Share.appex", "XPCServices/Agent.xpc", "Library/Helper.app", "Tools/Worker/Contents"] {
            let directory = host + "/Contents/" + name
            let plist = directory + "/Info.plist"
            write(plist)
            let info = ["CFBundleIdentifier": "ABCDE12345.com.example.ONE-helper"]
            try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0).write(to: URL(fileURLWithPath: plist))
            let report = apps.inventory()
            XCTAssertFalse(report.incomplete)
            XCTAssertFalse(try XCTUnwrap(report.apps.first { $0.path == app }).related.contains(where: \.selectable), name)
            XCTAssertThrowsError(try apps.review(app: app, related: [settings]), name)
            try FileManager.default.removeItem(atPath: directory)
        }
    }

    func testUnreadableClientMetadataPreventsClaimingData() throws {
        let selection = try apps.review(app: app, related: [cache])[0]
        let host = root + "/Host.app"
        try install(host, id: "org.test.host")
        let helper = host + "/Contents/XPCServices/Agent.xpc"
        write(helper + "/Info.plist", "invalid")
        let report = apps.inventory()
        XCTAssertTrue(report.incomplete)
        XCTAssertEqual(report.incompletePath, helper + "/Info.plist")
        XCTAssertEqual(consume(selection).reason, "app_refused")
        XCTAssertTrue(exists(cache))
        XCTAssertEqual(try apps.review(app: app).map(\.path), [app])
    }

    func testLinkedClientDirectoriesBlockRelatedMovesWithoutFollowingLinks() throws {
        let host = root + "/Host.app"
        try install(host, id: "org.test.host", program: "Host")
        try FileManager.default.createDirectory(atPath: host + "/Contents/Library", withIntermediateDirectories: true)
        let outside = home + "/Outside"
        try install(outside + "/Helper.app", id: "com.example.one", program: "Helper")
        try FileManager.default.createDirectory(atPath: host + "/Contents/Resources", withIntermediateDirectories: true)
        for link in [root + "/Other", host + "/Contents/Library/LoginItems", host + "/Contents/Resources/Other"] {
            let selection = try XCTUnwrap(apps.review(app: app, related: [cache]).first)
            XCTAssertEqual(symlink(outside, link), 0)
            write("processes", Measure.parent(link) + "//./" + Leftovers.basename(link) + "/Helper.app/Contents/MacOS/Helper\n")
            XCTAssertTrue(apps.inventory().incomplete)
            XCTAssertThrowsError(try apps.review(app: app, related: [cache]))
            XCTAssertEqual(consume(selection).reason, "app_refused")
            XCTAssertTrue(exists(cache))
            XCTAssertEqual(try apps.review(app: app).map(\.path), [app])
            XCTAssertEqual(unlink(link), 0)
        }
    }

    func testLinkToAFileDoesNotHideAnAppUnlessAProcessUsesIt() throws {
        let link = root + "/Python 3.11/Python Documentation.html"
        folder("Apps/Python 3.11")
        write(home + "/Library/Documentation/index.html")
        XCTAssertEqual(symlink(home + "/Library/Documentation/index.html", link), 0)
        XCTAssertFalse(apps.inventory().incomplete)
        XCTAssertEqual(try apps.review(app: app, related: [cache]).map(\.path), [cache, app])
        write("processes", link + "\n")
        let running = apps.inventory()
        XCTAssertEqual(running.incompletePath, link)
        XCTAssertEqual(running.incompleteReason, .runningLink)
        write("processes", "")
        for target in [home + "/Library/Documentation", home + "/Missing"] {
            XCTAssertEqual(unlink(link), 0)
            XCTAssertEqual(symlink(target, link), 0)
            XCTAssertEqual(apps.inventory().incompletePath, link, target)
        }
    }

    func testSkippedAppBlocksNewAndReviewedDataSelections() throws {
        let alias = root + "/Other.app"
        let outside = home + "/Outside.app"
        try install(outside, id: "com.example.one", program: "Other")
        for target in [outside, home + "/Missing.app"] {
            let selections = try apps.review(app: app, related: [cache, settings])
            XCTAssertEqual(symlink(target, alias), 0)
            let report = apps.inventory()
            XCTAssertFalse(report.incomplete)
            XCTAssertEqual(report.skippedLinkedFolders, [alias])
            XCTAssertEqual(report.apps.map(\.path), [app])
            let related = try XCTUnwrap(report.apps.first).related
            XCTAssertEqual(related.map(\.path), [cache, settings])
            XCTAssertFalse(related.contains(where: \.selectable))
            XCTAssertThrowsError(try apps.review(app: alias))
            for selection in selections.dropLast() {
                XCTAssertThrowsError(try apps.review(app: app, related: [selection.path]))
                XCTAssertEqual(consume(selection).reason, "app_refused")
                XCTAssertTrue(exists(selection.path))
            }
            XCTAssertEqual(try apps.review(app: app).map(\.path), [app])
            XCTAssertEqual(unlink(alias), 0)
        }
    }

    func testNestedAppLinksAreReportedAndBlockOnlyRelatedDataUnlessRunning() throws {
        let neighbor = root + "/Utilities/Neighbor.app"
        try install(neighbor, id: "org.test.neighbor", program: "Neighbor")
        let selections = try apps.review(app: app, related: [cache])
        folder("Apps/Utilities/Vendor")
        let alias = root + "/Utilities/Other.app"
        let broken = root + "/Utilities/Vendor/Missing.APP"
        XCTAssertEqual(symlink(app, alias), 0)
        XCTAssertEqual(symlink(home + "/Missing", broken), 0)
        let report = apps.inventory()
        XCTAssertFalse(report.incomplete)
        XCTAssertEqual(report.skippedLinkedFolders, [alias, broken])
        XCTAssertEqual(report.apps.map(\.path), [app, neighbor])
        XCTAssertEqual(try apps.review(app: neighbor).map(\.path), [neighbor])
        XCTAssertFalse(try XCTUnwrap(report.apps.first).related.contains(where: \.selectable))
        XCTAssertThrowsError(try apps.review(app: alias))
        XCTAssertThrowsError(try apps.review(app: app, related: [cache]))
        XCTAssertEqual(consume(selections[0]).reason, "app_refused")
        XCTAssertTrue(exists(cache))
        XCTAssertEqual(try apps.review(app: app).map(\.path), [app])
        write("processes", alias + "//./Contents/MacOS/Other\n")
        XCTAssertEqual(apps.inventory().incompletePath, alias)
        XCTAssertEqual(consume(selections[1]).reason, "app_refused")
        XCTAssertTrue(exists(document))
        write("processes", "")
        XCTAssertEqual(consume(try apps.review(app: app)[0]).result, "trashed")
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: alias), app)
        XCTAssertTrue(exists(cache))
    }

    func testRunningLinkedHelperWithTwoLeadingSlashesBlocksReviewAndMove() throws {
        let alias = root + "/Utilities/Linked.app"
        folder("Apps/Utilities")
        XCTAssertEqual(symlink(app, alias), 0)
        let selection = try apps.review(app: app)[0]
        write("processes", "/" + alias + "/Contents/MacOS/Worker\n")
        XCTAssertEqual(apps.inventory().incompletePath, alias)
        XCTAssertThrowsError(try apps.review(app: app))
        XCTAssertEqual(consume(selection).reason, "app_refused")
        XCTAssertTrue(exists(document))
    }

    func testUnreadableSubfolderDoesNotHideLaterAppLinks() throws {
        let unreadable = root + "/Blocked"
        let alias = root + "/Utilities/Other.app"
        folder("Apps/Blocked")
        folder("Apps/Utilities")
        XCTAssertEqual(symlink(app, alias), 0)
        XCTAssertEqual(chmod(unreadable, 0), 0)
        defer { XCTAssertEqual(chmod(unreadable, 0o700), 0) }
        let report = apps.inventory()
        XCTAssertEqual(report.incompletePath, unreadable)
        XCTAssertEqual(report.skippedLinkedFolders, [alias])
        XCTAssertThrowsError(try apps.review(app: app))
    }

    func testSkippedAppDoesNotHideRunningLinksOrOtherErrors() throws {
        let alias = root + "/Other.app"
        let selection = try apps.review(app: app)[0]
        XCTAssertEqual(symlink(app, alias), 0)
        for path in [alias, alias + "//./Contents/MacOS/Other"] {
            write("processes", path + "\n")
            XCTAssertTrue(apps.inventory().incomplete)
            XCTAssertEqual(consume(selection).reason, "app_refused")
        }
        write("processes", "")
        XCTAssertEqual(symlink(home + "/Missing", root + "/Other"), 0)
        XCTAssertTrue(apps.inventory().incomplete)
        write(root + "/Invalid.app")
        XCTAssertThrowsError(try apps.review(app: app))
        XCTAssertTrue(exists(document))
    }

    func testLinkedAppLaunchDuringRevalidationRefusesBundleMove() throws {
        let selection = try apps.review(app: app)[0]
        XCTAssertEqual(symlink(app, root + "/Other.app"), 0)
        write("bin/ps", """
        #!/bin/sh
        echo /sbin/launchd
        if [ -f "$HOME/probed" ]; then echo "$HOME/Apps/Other.app/Contents/MacOS/Other"; fi
        : > "$HOME/probed"
        """)
        XCTAssertEqual(chmod(home + "/bin/ps", 0o700), 0)
        service.rename = { _, _, _, _ in
            XCTFail("Attempted to move a bundle after a linked app started")
            return -1
        }
        XCTAssertEqual(consume(selection).reason, "app_refused")
        XCTAssertTrue(exists(document))
    }

    func testSkippedAppAvoidsUnneededFrameworkOwnershipScan() throws {
        let host = root + "/Host.app"
        let framework = host + "/Contents/Frameworks/Host.framework"
        let otherCache = home + "/Library/Caches/com.example.host"
        try install(host, id: "com.example.host")
        write(otherCache + "/file")
        write(framework + "/Versions/A/XPCServices/Agent.xpc/Info.plist", "invalid")
        XCTAssertEqual(symlink("A", framework + "/Versions/Current"), 0)
        XCTAssertEqual(symlink("Versions/Current/XPCServices", framework + "/XPCServices"), 0)
        XCTAssertEqual(symlink(app, root + "/Other.app"), 0)
        let report = apps.inventory()
        XCTAssertFalse(report.incomplete)
        XCTAssertFalse(report.apps.flatMap(\.related).contains(where: \.selectable))
        let owner = try XCTUnwrap(report.apps.first { $0.path == app })
        XCTAssertEqual(owner.related.map(\.path), [cache, settings])
        XCTAssertEqual(try apps.review(app: app).map(\.path), [app])
        XCTAssertThrowsError(try apps.review(app: app, related: [cache]))
        XCTAssertEqual(unlink(root + "/Other.app"), 0)
        XCTAssertTrue(apps.inventory().incomplete)
    }

    func testFrameworkLinksLeavePhysicalClientsInOwnershipChecks() throws {
        let host = root + "/Host.app"
        let framework = host + "/Contents/Frameworks/Host.framework"
        let service = framework + "/Versions/A/XPCServices/Agent.xpc"
        try install(host, id: "org.test.host")
        try install(service, id: "org.test.agent")
        try install(framework + "/Versions/A/Helpers/Helper.app", id: "org.test.helper")
        XCTAssertEqual(symlink("../Versions/A", framework + "/Versions/Stable"), 0)
        XCTAssertEqual(symlink("Stable", framework + "/Versions/Current"), 0)
        XCTAssertEqual(symlink("Versions/Current/XPCServices", framework + "/XPCServices"), 0)
        XCTAssertEqual(symlink("./Versions/A/Helpers", framework + "/Helpers"), 0)
        write(framework + "/Versions/A/Resources/tool")
        XCTAssertEqual(symlink("../Resources/tool", framework + "/Versions/A/Helpers/tool"), 0)
        XCTAssertFalse(apps.inventory().incomplete)
        XCTAssertThrowsError(try apps.review(app: host))
        let selection = try apps.review(app: app, related: [cache])[0]
        write("processes", framework + "/XPCServices/Agent.xpc/Contents/MacOS/Agent\n")
        let running = apps.inventory()
        XCTAssertFalse(running.incomplete)
        XCTAssertEqual(running.apps.first { $0.path == host }?.running, true)
        XCTAssertEqual(try apps.review(app: app, related: [cache]).map(\.path), [cache, app])
        write("processes", "")
        try install(service, id: "com.example.one")
        XCTAssertFalse(apps.inventory().incomplete)
        XCTAssertThrowsError(try apps.review(app: app, related: [cache]))
        XCTAssertEqual(consume(selection).reason, "app_refused")
        XCTAssertTrue(exists(cache))
    }

    func testNestedAppLinksMayReachTheirOutermostAppOnly() throws {
        let host = root + "/Host.app"
        let nested = host + "/Contents/Applications/Nested.app"
        let link = nested + "/Contents/SystemFrameworks"
        try install(host, id: "org.test.host")
        try install(nested, id: "org.test.nested")
        write(host + "/Contents/SystemFrameworks/file")
        XCTAssertEqual(symlink("../../../SystemFrameworks", link), 0)
        XCTAssertFalse(apps.inventory().incomplete)
        XCTAssertEqual(try apps.review(app: app, related: [cache]).map(\.path), [cache, app])
        try install(nested + "/Contents/Helper.app", id: "com.example.one")
        XCTAssertThrowsError(try apps.review(app: app, related: [cache]))
        XCTAssertEqual(unlink(link), 0)
        folder("Apps/SystemFrameworks")
        XCTAssertEqual(symlink("../../../../../SystemFrameworks", link), 0)
        XCTAssertEqual(apps.inventory().incompletePath, link)
    }

    func testUntrustedFrameworkLinksCannotEstablishOwnership() throws {
        let host = root + "/Host.app"
        let framework = host + "/Contents/Frameworks/Host.framework"
        let versions = framework + "/Versions"
        let link = framework + "/XPCServices"
        try install(host, id: "org.test.host")
        try install(versions + "/A/XPCServices/Agent.xpc", id: "org.test.agent")
        let selection = try apps.review(app: app, related: [cache])[0]
        XCTAssertEqual(symlink("Versions/Current/XPCServices", link), 0)
        folder("Apps/Host.app.backup/XPCServices")
        for target in ["../../../../../Host.app.backup", "../../../../../Host.app/Contents/Frameworks/Host.framework/Versions/A",
                       versions + "/A", "Missing", "Current"] {
            XCTAssertEqual(symlink(target, versions + "/Current"), 0)
            XCTAssertEqual(apps.inventory().incompletePath, link, target)
            XCTAssertEqual(consume(selection).reason, "app_refused", target)
            XCTAssertEqual(unlink(versions + "/Current"), 0)
        }
        XCTAssertEqual(unlink(link), 0)
        XCTAssertEqual(symlink(versions + "/A/XPCServices", link), 0)
        XCTAssertTrue(apps.inventory().incomplete)
        XCTAssertEqual(unlink(link), 0)
        XCTAssertEqual(symlink("Versions/B/XPCServices", link), 0)
        folder("Outside/XPCServices")
        XCTAssertEqual(symlink(home + "/Outside", versions + "/B"), 0)
        XCTAssertTrue(apps.inventory().incomplete)
        XCTAssertThrowsError(try apps.review(app: app, related: [cache]))
        XCTAssertTrue(exists(cache))
    }

    func testFileLinkWithTrailingSlashIsNotAValidHelper() throws {
        let host = root + "/Host.app"
        try install(host, id: "org.test.host")
        let folder = host + "/Contents/Helpers"
        write(folder + "/tool")
        XCTAssertEqual(symlink("tool/", folder + "/alias"), 0)
        XCTAssertEqual(apps.inventory().incompletePath, folder + "/alias")
    }

    func testClientAliasCannotHideFlatMetadata() throws {
        let host = root + "/Host.app"
        try install(host, id: "org.test.host")
        let alias = host + "/Contents/Agent.xpc"
        let info = ["CFBundleIdentifier": "com.example.one"]
        let metadata = host + "/Contents/Resources/Agent/Info.plist"
        write(metadata)
        try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0).write(to: URL(fileURLWithPath: metadata))
        XCTAssertEqual(symlink("Resources/Agent", alias), 0)
        XCTAssertEqual(apps.inventory().incompletePath, alias)
        XCTAssertThrowsError(try apps.review(app: app, related: [cache]))
    }

    func testLinkedNestedClientCannotEstablishOwnership() throws {
        let host = root + "/Host.app"
        let helper = host + "/Contents/Helper.app"
        let outside = home + "/Outside.app"
        try install(host, id: "org.test.host")
        try install(outside, id: "org.test.other")
        XCTAssertEqual(symlink(outside, helper), 0)
        XCTAssertTrue(apps.inventory().incomplete)
        XCTAssertThrowsError(try apps.review(app: app, related: [settings]))
        XCTAssertEqual(unlink(helper), 0)
        try install(helper, id: "org.test.other")
        XCTAssertEqual(try apps.review(app: app, related: [settings]).map(\.path), [settings, app])
    }

    func testSharedDomainsAreNeverSelectableEvenWhenABundleUsesThatName() throws {
        let shared = root + "/Shared.app"
        let path = home + "/Library/Caches/com.example.shared"
        try install(shared, id: "com.example.shared")
        write(path + "/data")
        XCTAssertThrowsError(try apps.review(app: shared, related: [path])) {
            XCTAssertEqual($0 as? AppInventory.Refusal, .related)
        }
        XCTAssertTrue(exists(path))
    }

    func testProtectedPrivilegedAndVendorUninstallerAreReportOnly() throws {
        let apple = root + "/Protected.app"
        try install(apple, id: "com.apple.Protected")
        XCTAssertThrowsError(try apps.review(app: apple)) {
            XCTAssertEqual($0 as? AppInventory.Refusal, .protected)
        }
        let selection = try apps.review(app: app)[0]
        let helper = home + "/SystemLibrary/PrivilegedHelperTools/com.example.helper"
        write(helper)
        XCTAssertTrue(try XCTUnwrap(apps.inventory().apps.first).privilegedServices.contains(helper))
        XCTAssertThrowsError(try apps.review(app: app)) {
            XCTAssertEqual($0 as? AppInventory.Refusal, .service)
        }
        XCTAssertEqual(consume(selection).reason, "app_refused")
        XCTAssertEqual(unlink(helper), 0)
        let uninstaller = root + "/Uninstall One App.app"
        try install(uninstaller, id: "com.example.remove")
        XCTAssertTrue(try XCTUnwrap(apps.inventory().apps.first).uninstallers.contains(uninstaller))
        XCTAssertThrowsError(try apps.review(app: app)) {
            XCTAssertEqual($0 as? AppInventory.Refusal, .uninstaller)
        }
        XCTAssertThrowsError(try apps.review(app: uninstaller))
        try install(apple, id: "org.test.product", privileged: true)
        XCTAssertThrowsError(try apps.review(app: apple))
    }

    func testOwnerAndNestedChangesInvalidateRelatedSelections() throws {
        let selections = try apps.review(app: app, related: [cache, settings])
        write(document, "modified")
        for selection in selections { XCTAssertEqual(consume(selection).reason, "app_refused") }
        let fresh = try apps.review(app: app, related: [cache])
        write(cache + "/nested/data", "modified")
        XCTAssertEqual(consume(fresh[0]).reason, "app_refused")
        XCTAssertTrue(exists(cache))
        XCTAssertTrue(exists(app))
    }

    func testLaunchAndUnavailableProcessTableRefuseConsumption() throws {
        let selections = try apps.review(app: app, related: [settings])
        write("processes", app + "/Contents/MacOS/Example\n")
        XCTAssertEqual(apps.inventory().apps.first?.running, true)
        for selection in selections { XCTAssertEqual(consume(selection).reason, "app_refused") }
        XCTAssertThrowsError(try apps.review(app: app)) {
            XCTAssertEqual($0 as? AppInventory.Refusal, .running)
        }
        write("processes", "Example\n")
        XCTAssertTrue(try XCTUnwrap(apps.inventory().apps.first?.running))
        XCTAssertEqual(consume(selections[0]).reason, "app_refused")
        XCTAssertEqual(unlink(home + "/bin/ps"), 0)
        let report = apps.inventory()
        XCTAssertTrue(report.incomplete)
        XCTAssertEqual(report.incompleteReason, .processesUnavailable)
        XCTAssertNil(report.incompletePath)
        XCTAssertNil(report.apps.first?.running)
        XCTAssertThrowsError(try apps.review(app: app)) {
            XCTAssertEqual($0 as? AppInventory.Refusal, .incomplete)
        }
        XCTAssertTrue(exists(app))
        XCTAssertTrue(exists(settings))
    }

    func testReviewExplainsALaunchAtRevalidationWithoutProbingAgain() throws {
        write("bin/ps", """
        #!/bin/sh
        echo /sbin/launchd
        if [ -f "$HOME/probes" ]; then echo "$HOME/Apps/One App.app/Contents/MacOS/Example"; fi
        echo probe >> "$HOME/probes"
        """)
        XCTAssertEqual(chmod(home + "/bin/ps", 0o700), 0)
        XCTAssertThrowsError(try apps.review(app: app)) {
            XCTAssertEqual($0 as? AppInventory.Refusal, .running)
        }
        XCTAssertEqual(try String(contentsOfFile: home + "/probes", encoding: .utf8), "probe\nprobe\n")
        XCTAssertTrue(exists(document))
    }

    func testAppFolderAndLibraryCannotEscapeOrDisappear() throws {
        let selection = try apps.review(app: app, related: [cache])[0]
        XCTAssertEqual(rename(root, root + "-saved"), 0)
        XCTAssertFalse(apps.inventory().apps.contains { $0.path == app })
        XCTAssertTrue(apps.inventory().incomplete)
        XCTAssertEqual(symlink(root + "-saved", root), 0)
        XCTAssertTrue(apps.inventory().incomplete)
        XCTAssertEqual(consume(selection).reason, "app_refused")
        XCTAssertEqual(unlink(root), 0)
        XCTAssertEqual(rename(root + "-saved", root), 0)
        let parent = Measure.parent(cache)
        XCTAssertEqual(rename(parent, parent + "-saved"), 0)
        XCTAssertEqual(symlink(parent + "-saved", parent), 0)
        XCTAssertThrowsError(try apps.review(app: app, related: [cache]))
        XCTAssertNotEqual(consume(selection).result, "trashed")
        XCTAssertTrue(exists(cache))
        XCTAssertTrue(exists(document))
    }

    func testDifferentDeviceAndInterruptedMoveDoNotLoseData() throws {
        let directory = try ReviewedTrash.Directory(home)
        let files = AppFiles(device: directory.info.st_dev &+ 1)
        XCTAssertThrowsError(try files.directory(app))
        let selections = try apps.review(app: app, related: [cache])
        let rename = service.rename
        var calls = 0
        service.rename = { source, name, target, targetName in
            calls += 1
            if calls == 2 { errno = EXDEV; return -1 }
            return rename(source, name, target, targetName)
        }
        let outcome = consume(selections[0])
        XCTAssertEqual(outcome.result, "failed")
        XCTAssertEqual(outcome.reason, "move_failed")
        XCTAssertNil(outcome.destination)
        XCTAssertTrue(exists(cache + "/nested/data"))
        XCTAssertTrue(exists(document))
    }

    func testNestedUninstallerAndAssociatedDaemonDoNotNeedMatchingNames() throws {
        let helper = home + "/SystemLibrary/LaunchDaemons/org.other.helper.plist"
        let info = ["AssociatedBundleIdentifiers": ["com.example.one"]]
        write(helper)
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: URL(fileURLWithPath: helper))
        let uninstaller = app + "/Contents/Resources/Uninstall.app"
        try install(uninstaller, id: "org.test.remove")
        let entry = try XCTUnwrap(apps.inventory().apps.first)
        XCTAssertEqual(entry.uninstallers, [uninstaller])
        XCTAssertEqual(entry.privilegedServices, [helper])
        XCTAssertFalse(entry.related.contains(where: \.selectable))
        XCTAssertThrowsError(try apps.review(app: app))
    }

    func testVendorUninstallerInSystemSupportBlocksAnExistingSelection() throws {
        let selection = try apps.review(app: app)[0]
        let path = home + "/SystemLibrary/Application Support/Example/Uninstall.tool"
        write(path)
        XCTAssertEqual(apps.inventory().apps.first?.uninstallers, [path])
        XCTAssertEqual(consume(selection).reason, "app_refused")
        XCTAssertTrue(exists(app))
    }

    func testInventoryReportsOnlyFirstFailureAndQuotesItsPath() throws {
        let name = "Odd \"name\"\t\n\u{1b}[2J\u{9b}2J\u{202e}\u{2028}雪.app"
        let path = root + "/Utilities/" + name
        write(path)
        write(root + "/Utilities/Z.app")
        XCTAssertEqual(unlink(home + "/bin/ps"), 0)
        let report = apps.inventory()
        XCTAssertTrue(report.incomplete)
        XCTAssertFalse(report.apps.flatMap(\.related).contains(where: \.selectable))
        let output = try report.json()
        XCTAssertFalse(output.contains { $0.isNewline })
        XCTAssertFalse(output.contains("\u{9b}"))
        XCTAssertFalse(output.contains("\u{202e}"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any])
        XCTAssertEqual(json["incomplete_reason"] as? String, "unverified")
        XCTAssertEqual(json["incomplete_path"] as? String, path)
        let text = report.text(I18n(lang: .en, translations: [:]))
        XCTAssertTrue(text.contains("\"\(root)/Utilities/Odd \\\"name\\\"\\t\\n\\u001b[2J\\u009b2J\\u202e\\u2028雪.app\""))
        XCTAssertFalse(text.contains("Z.app"))
        XCTAssertFalse(exists(service.env.stateDir))
    }

    func testInventoryIdentifiesBadBundleServiceAndMissingHelperMetadata() throws {
        let invalid = root + "/Invalid.app"
        folder("Apps/Invalid.app")
        XCTAssertEqual(apps.inventory().incompletePath, invalid + "/Contents/Info.plist")
        XCTAssertEqual(rmdir(invalid), 0)
        let daemon = home + "/SystemLibrary/LaunchDaemons/invalid.plist"
        write(daemon, "private data")
        let report = apps.inventory()
        XCTAssertEqual(report.incompletePath, daemon)
        XCTAssertFalse(try report.json().contains("private data"))
        XCTAssertEqual(unlink(daemon), 0)
        let helper = app + "/Contents/XPCServices/Missing.xpc"
        write(helper + "/other")
        XCTAssertEqual(apps.inventory().incompletePath, helper)
    }

    func testUnreadableSupportFolderBlocksOnlyTheAppsItMayBelongTo() throws {
        let other = root + "/Other.app"
        let locked = home + "/Library/Application Support/Other"
        try install(other, id: "org.test.product")
        let selection = try apps.review(app: other)[0]
        write(locked + "/Uninstall.tool")
        XCTAssertEqual(chmod(locked, 0), 0)
        defer { XCTAssertEqual(chmod(locked, 0o700), 0) }
        let report = apps.inventory()
        XCTAssertTrue(report.incomplete)
        XCTAssertEqual(report.incompletePath, locked)
        XCTAssertEqual(report.apps.map(\.unverifiedPath), [nil, locked])
        XCTAssertEqual(report.apps.first?.related.filter(\.selectable).map(\.path), [cache, settings])
        XCTAssertThrowsError(try apps.review(app: other)) {
            XCTAssertEqual(($0 as? AppInventory.UnverifiedPath)?.path, locked)
        }
        XCTAssertEqual(consume(selection).reason, "app_refused")
        XCTAssertTrue(exists(other))
        for selection in try apps.review(app: app, related: [cache]) { XCTAssertEqual(consume(selection).result, "trashed") }
    }

    func testLaunchDaemonProgramAliasesBlockReviewAndConsumption() throws {
        let daemon = home + "/SystemLibrary/LaunchDaemons/org.test.daemon.plist"
        let executable = app + "/Contents/MacOS/Example"
        let alias = home + "/Launcher"
        XCTAssertEqual(symlink(executable, alias), 0)
        let paths = [root + "//One App.app/Contents/MacOS/Example",
                     root + "/./One App.app/Contents/../Contents/MacOS/Example",
                     root + "/one app.app/contents/macos/example", alias]
        let sibling = root + "/One App.app-copy.app"
        try install(sibling, id: "org.other.copy")
        for path in paths {
            let selection = try apps.review(app: app)[0]
            for info: [String: Any] in [["Program": path], ["ProgramArguments": [path]],
                                        ["Program": "/bin/sh", "ProgramArguments": ["sh", path]]] {
                write(daemon)
                try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: URL(fileURLWithPath: daemon))
                let report = apps.inventory()
                XCTAssertFalse(report.incomplete)
                XCTAssertEqual(report.apps.first { $0.path == app }?.privilegedServices, [daemon], path)
                XCTAssertEqual(report.apps.first { $0.path == sibling }?.privilegedServices, [])
                XCTAssertThrowsError(try apps.review(app: app))
                XCTAssertEqual(consume(selection).reason, "app_refused", path)
                guard exists(app) else { XCTFail("Moved a service owner"); return }
                XCTAssertEqual(unlink(daemon), 0)
            }
        }
    }

    func testDaemonAddedDuringEitherRenameRestoresBundle() throws {
        let daemon = home + "/SystemLibrary/LaunchDaemons/org.test.daemon.plist"
        let alias = home + "/Launcher"
        XCTAssertEqual(symlink(app + "/Contents/MacOS/Example", alias), 0)
        let rename = service.rename
        for step in [1, 2] {
            let selection = try apps.review(app: app)[0]
            let program = step == 1 ? alias : home + "/.Trash/One App.app/Contents/MacOS/Example"
            let bytes = try PropertyListSerialization.data(fromPropertyList: ["ProgramArguments": [program]], format: .xml, options: 0)
            var moves = 0
            service.rename = { source, name, target, targetName in
                let result = rename(source, name, target, targetName)
                moves += 1
                if moves == step { self.write(daemon, String(decoding: bytes, as: UTF8.self)) }
                return result
            }
            XCTAssertEqual(consume(selection).reason, "app_refused")
            XCTAssertEqual(moves, step + 1)
            XCTAssertTrue(exists(document))
            XCTAssertEqual(unlink(daemon), 0)
        }
        service.rename = rename
    }

    func testLinkedReportingFolderIsSkippedButImportantRootsStayStrict() throws {
        let saved = home + "/Library/Saved Application State"
        let physical = home + "/Physical"
        write(physical + "/com.example.one.savedState/file")
        XCTAssertEqual(symlink(physical, saved), 0)
        let report = apps.inventory()
        XCTAssertFalse(report.incomplete)
        XCTAssertFalse(try XCTUnwrap(report.apps.first).related.contains { $0.path.hasPrefix(saved) })
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try report.json().utf8)) as? [String: Any])
        XCTAssertEqual(json["skipped_linked_folders"] as? [String], [saved])
        XCTAssertTrue(report.text(I18n(lang: .en, translations: [:])).contains(saved))
        XCTAssertEqual(report.apps.first?.related.filter(\.selectable).map(\.path), [cache, settings])
        let selection = try apps.review(app: app)[0]
        folder("SystemLibrary")
        for path in [Measure.parent(cache), Measure.parent(settings), home + "/Library/Application Support",
                     home + "/SystemLibrary/LaunchDaemons", home + "/SystemLibrary/PrivilegedHelperTools"] {
            let existed = exists(path)
            if existed { XCTAssertEqual(rename(path, path + "-saved"), 0) }
            XCTAssertEqual(symlink(physical, path), 0)
            XCTAssertEqual(apps.inventory().incompletePath, path)
            XCTAssertEqual(consume(selection).result, "refused", path)
            XCTAssertTrue(exists(app))
            XCTAssertEqual(unlink(path), 0)
            if existed { XCTAssertEqual(rename(path + "-saved", path), 0) }
        }
        XCTAssertEqual(consume(selection).result, "trashed")
        XCTAssertTrue(exists(physical + "/com.example.one.savedState/file"))
    }

    func testInventoryEscapesControlCharactersAndNeverTreatsThemAsConsent() throws {
        let path = root + "/Two\tItems\nHere.app"
        try install(path, id: "org.test.product")
        let report = apps.inventory()
        XCTAssertFalse(report.incomplete)
        XCTAssertEqual(report.apps.last?.path, path)
        XCTAssertTrue(report.text(I18n(lang: .en, translations: [:])).contains("Two\\tItems\\nHere.app"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try report.json().utf8)) as? [String: Any])
        XCTAssertEqual((json["apps"] as? [[String: Any]])?.last?["path"] as? String, path)
        XCTAssertThrowsError(try apps.review(app: path))
        XCTAssertTrue(exists(path))
    }

    func testRefusesASecondOwnerDuringEitherRename() throws {
        let rename = service.rename
        for step in [1, 2] {
            let selection = try apps.review(app: app, related: [cache])[0]
            var moves = 0
            let second = root + "/Vendor/Suite/Tools/Copy.app"
            service.rename = { source, name, target, targetName in
                let result = rename(source, name, target, targetName)
                moves += 1
                if moves == step {
                    do { try self.install(second, id: "com.example.one") }
                    catch { XCTFail("Could not install fixture") }
                }
                return result
            }
            XCTAssertEqual(consume(selection).reason, "app_refused")
            XCTAssertTrue(exists(cache))
            XCTAssertTrue(exists(app))
            try FileManager.default.removeItem(atPath: second)
        }
        service.rename = rename
    }

    func testHelperInNumberedTrashBundleBlocksEitherProcessProbe() throws {
        let helper = "/Contents/MacOS/Worker"
        let target = home + "/.Trash/One App 2.app"
        write(app + helper)
        XCTAssertEqual(chmod(app + helper, 0o700), 0)
        write(".Trash/One App.app/keep")
        for launch in ["first", "second", "unrelated"] {
            let selection = try apps.review(app: app)[0]
            write("bin/ps", """
            #!/bin/sh
            echo /sbin/launchd
            [ -f "$HOME/.Trash/One App 2.app\(helper)" ] || exit 0
            if [ -f "$HOME/probed" ]; then probe=second; else probe=first; fi
            echo "$probe" > "$HOME/probed"
            if [ "$probe" = "\(launch)" ]; then
                echo "$HOME/.Trash/One App 2.app\(helper)"
            else
                echo "$HOME/.Trash/One App 20.app\(helper)"
            fi
            """)
            XCTAssertEqual(chmod(home + "/bin/ps", 0o700), 0)
            let outcome = consume(selection)
            if launch == "unrelated" {
                XCTAssertEqual(outcome.destination, target)
                XCTAssertEqual(outcome.result, "trashed")
            } else {
                XCTAssertEqual(outcome.reason, "app_refused", launch)
                XCTAssertTrue(exists(app + helper))
                XCTAssertFalse(exists(target))
            }
            if exists(target) { XCTAssertEqual(renameatx_np(AT_FDCWD, target, AT_FDCWD, app, UInt32(RENAME_EXCL)), 0) }
            XCTAssertEqual(unlink(home + "/probed"), 0)
            XCTAssertTrue(exists(home + "/.Trash/One App.app/keep"))
        }
    }

    func testRewriteDuringLastProcessProbeRollsBackBundle() throws {
        let selection = try apps.review(app: app)[0]
        write(".Trash/One App.app/keep")
        write("bin/ps", """
        #!/bin/sh
        printf '/sbin/launchd\\n'
        program="$HOME/.Trash/One App 2.app/Contents/MacOS/Example"
        if [ -f "$program" ]; then
            if [ -f "$HOME/probed" ]; then printf y > "$program"; fi
            : > "$HOME/probed"
        fi
        """)
        XCTAssertEqual(chmod(home + "/bin/ps", 0o700), 0)
        XCTAssertEqual(consume(selection).reason, "app_refused")
        XCTAssertEqual(try String(contentsOfFile: app + "/Contents/MacOS/Example", encoding: .utf8), "y")
        XCTAssertTrue(exists(home + "/.Trash/One App.app/keep"))
        XCTAssertFalse(exists(home + "/.Trash/One App 2.app"))
    }

    func testStagingAndTrashRecheckTreeLaunchAndOwner() throws {
        let rename = service.rename
        let alias = root + "/Other.app"
        for step in [1, 2] {
            for change in ["tree", "launch", "owner", "link"] {
                let related = change == "owner" || change == "link"
                let selection = try apps.review(app: app, related: related ? [cache] : [])[0]
                var moves = 0
                service.rename = { source, name, target, targetName in
                    let result = rename(source, name, target, targetName)
                    moves += 1
                    if moves == step {
                        if change == "tree" {
                            let file = openat(target, targetName + "/Contents/Resources/nested/file", O_WRONLY)
                            XCTAssertEqual(Darwin.write(file, "modified", 8), 8)
                            XCTAssertEqual(close(file), 0)
                        } else if change == "launch" {
                            self.write("processes", self.app + "/Contents/MacOS/Example\n")
                        } else if change == "link" {
                            XCTAssertEqual(symlink(self.app, alias), 0)
                        } else {
                            self.write(self.document, "modified")
                        }
                    }
                    return result
                }
                XCTAssertEqual(consume(selection).reason, "app_refused", "\(change) during rename \(step)")
                XCTAssertEqual(moves, step + 1)
                XCTAssertTrue(exists(document))
                XCTAssertTrue(exists(cache))
                if change == "link" { XCTAssertEqual(unlink(alias), 0) }
                write("processes", "")
                write(document, "original")
            }
        }
        service.rename = rename
    }

    func testRefusesUnknownPathsSymlinksHardLinksAndUntrustedInfo() throws {
        let outside = home + "/Other.app"
        try install(outside, id: "org.test.other")
        XCTAssertThrowsError(try apps.review(app: outside))
        XCTAssertThrowsError(try apps.review(app: app, related: [cache, cache]))
        let selected = try apps.review(app: app, related: [cache])[0]
        XCTAssertEqual(symlink(outside, cache + "/nested/link"), 0)
        XCTAssertEqual(consume(selected).reason, "app_refused")
        XCTAssertThrowsError(try apps.review(app: app, related: [cache]))
        XCTAssertEqual(link(settings, app + "/Contents/Resources/link"), 0)
        XCTAssertThrowsError(try apps.review(app: app))
        let plist = app + "/Contents/Info.plist"
        XCTAssertEqual(unlink(plist), 0)
        XCTAssertEqual(symlink(outside + "/Contents/Info.plist", plist), 0)
        XCTAssertTrue(apps.inventory().incomplete)
        XCTAssertThrowsError(try apps.review(app: app))
        XCTAssertTrue(exists(outside))
        XCTAssertTrue(exists(settings))
    }
}
