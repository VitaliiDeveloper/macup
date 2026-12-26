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

    private func install(_ path: String, id: String, privileged: Bool = false) throws {
        let executable = path + "/Contents/MacOS/Example"
        write(executable)
        XCTAssertEqual(chmod(executable, 0o700), 0)
        var info: [String: Any] = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL", "CFBundleExecutable": "Example"]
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
        write(".Trash/com.example.one.plist", "collision")
        let results = selections.map(consume)
        XCTAssertEqual(results.map(\.result), ["trashed", "refused", "trashed"])
        XCTAssertEqual(results[1].reason, "collision")
        XCTAssertEqual(results[0].destination, home + "/.Trash/com.example.one")
        XCTAssertTrue(exists(settings))
        XCTAssertFalse(exists(app))
        XCTAssertTrue(exists(home + "/.Trash/com.example.one/nested/data"))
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
        XCTAssertTrue(exists(cache))
    }

    func testSharedDomainsAreNeverSelectableEvenWhenABundleUsesThatName() throws {
        let shared = root + "/Shared.app"
        let path = home + "/Library/Caches/com.example.shared"
        try install(shared, id: "com.example.shared")
        write(path + "/data")
        XCTAssertThrowsError(try apps.review(app: shared, related: [path]))
        XCTAssertTrue(exists(path))
    }

    func testProtectedPrivilegedAndVendorUninstallerAreReportOnly() throws {
        let apple = root + "/Protected.app"
        try install(apple, id: "com.apple.Protected")
        XCTAssertThrowsError(try apps.review(app: apple))
        let selection = try apps.review(app: app)[0]
        let helper = home + "/SystemLibrary/PrivilegedHelperTools/com.example.helper"
        write(helper)
        XCTAssertTrue(try XCTUnwrap(apps.inventory().apps.first).privilegedServices.contains(helper))
        XCTAssertEqual(consume(selection).reason, "app_refused")
        XCTAssertEqual(unlink(helper), 0)
        let uninstaller = root + "/Uninstall One App.app"
        try install(uninstaller, id: "com.example.remove")
        XCTAssertTrue(try XCTUnwrap(apps.inventory().apps.first).uninstallers.contains(uninstaller))
        XCTAssertThrowsError(try apps.review(app: app))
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
        XCTAssertThrowsError(try apps.review(app: app))
        write("processes", "Example\n")
        XCTAssertTrue(try XCTUnwrap(apps.inventory().apps.first?.running))
        XCTAssertEqual(consume(selections[0]).reason, "app_refused")
        XCTAssertEqual(unlink(home + "/bin/ps"), 0)
        let report = apps.inventory()
        XCTAssertTrue(report.incomplete)
        XCTAssertNil(report.apps.first?.running)
        XCTAssertThrowsError(try apps.review(app: app))
        XCTAssertTrue(exists(app))
        XCTAssertTrue(exists(settings))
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
        service.rename = { source, name, target in
            calls += 1
            if calls == 2 { errno = EXDEV; return -1 }
            return rename(source, name, target)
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
            let second = root + "/Copy.app"
            service.rename = { source, name, target in
                let result = rename(source, name, target)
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

    func testStagingAndTrashRecheckTreeLaunchAndOwner() throws {
        let rename = service.rename
        for step in [1, 2] {
            for change in ["tree", "launch", "owner"] {
                let related = change == "owner"
                let selection = try apps.review(app: app, related: related ? [cache] : [])[0]
                var moves = 0
                service.rename = { source, name, target in
                    let result = rename(source, name, target)
                    moves += 1
                    if moves == step {
                        if change == "tree" {
                            let file = openat(target, name + "/Contents/Resources/nested/file", O_WRONLY)
                            XCTAssertEqual(Darwin.write(file, "modified", 8), 8)
                            XCTAssertEqual(close(file), 0)
                        } else if change == "launch" {
                            self.write("processes", self.app + "/Contents/MacOS/Example\n")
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
