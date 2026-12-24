@testable import MacupCore
import XCTest

/// `macup apps`: which apps are installed, where each came from, and what Homebrew's cask catalog says about the others.
final class AppsTests: XCTestCase {
    var home = ""

    override func setUpWithError() throws {
        home = (NSTemporaryDirectory() as NSString).resolvingSymlinksInPath + "/macup-apps-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: home + "/bin", withIntermediateDirectories: true)
        _ = try write("#!/bin/bash\n[ \"$1 $2\" = 'list --cask' ] && echo 'macup-brewed macup-renamed macup-beta@beta'\n", "bin/brew")
        chmod(home + "/bin/brew", 0o755)
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: home) }

    @discardableResult func write(_ text: String, _ name: String) throws -> String {
        let path = "\(home)/\(name)"
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        return path
    }

    func app(_ name: String, _ keys: String, in folder: String = "Applications") throws {
        try write("<?xml version=\"1.0\"?><plist version=\"1.0\"><dict>\(keys)</dict></plist>", "\(folder)/\(name).app/Contents/Info.plist")
    }

    func version(_ text: String) -> String { "<key>CFBundleShortVersionString</key><string>\(text)</string>" }

    func cask(_ token: String, _ version: String, _ app: String) -> String {
        #"{"token":"\#(token)","version":\#(version),"artifacts":[{"zap":["x"]},{"app":\#(app)}]}"#
    }

    func catalog(_ casks: [String]) throws -> String { try write("[" + casks.joined(separator: ",") + "]", "cask.json") }

    func makeRun(_ argv: [String] = ["apps"], apps: String? = nil) throws -> Run {
        let env = try Env(["HOME": home, "PATH": "\(home)/bin:/usr/bin:/bin", "MACUP_PATH": "keep", "MACUP_APPS": apps ?? home + "/Applications"])
        let arguments = try Arguments.parse(argv)
        let settings = Settings(config: Config(env: env), env: env, cliSkip: arguments.cliSkip, cliOnly: arguments.cliOnly, cliEnable: arguments.cliEnable, cliLevel: arguments.level)
        let out = makeTestOutput()
        return Run(env: env, arguments: arguments, settings: settings, shell: Shell(env: env), out: out, report: Report(path: home + "/report.md", body: home + "/body"),
                   lock: RunLock(dir: home + "/lock", held: false), started: Date(), previous: "")
    }

    func testInventoryReadsWhatTheBundleSays() throws {
        try app("Full", version("1.2") + "<key>CFBundleVersion</key><string>345</string><key>CFBundleIdentifier</key><string>com.example.full</string>"
                + "<key>SUFeedURL</key><string>https://example.com/appcast.xml</string>")
        try app("Electron", "<key>CFBundleVersion</key><integer>7</integer>", in: "Applications/Suite")
        try write("owner: example\nrepo: app\nprovider: github\n", "Applications/Suite/Electron.app/Contents/Resources/app-update.yml")
        try FileManager.default.createDirectory(atPath: home + "/Applications/Empty.app", withIntermediateDirectories: true)
        let found = Updates.installedApps(try makeRun())
        XCTAssertEqual(found.apps, [
            InstalledApp(name: "Electron", path: home + "/Applications/Suite/Electron.app", version: "7", build: "7",
                         electron: ElectronFeed(url: "https://github.com/example/app/releases/latest/download/latest-mac.yml", source: .github)),
            InstalledApp(name: "Empty", path: home + "/Applications/Empty.app"),
            InstalledApp(name: "Full", path: home + "/Applications/Full.app", id: "com.example.full", version: "1.2", build: "345", feed: "https://example.com/appcast.xml"),
        ])
        XCTAssertEqual(found.unreadable, [])
    }

    func testEachAppHasAnOrigin() throws {
        func id(_ text: String) -> String { "<key>CFBundleIdentifier</key><string>\(text)</string>" }
        try app("Store", id("com.apple.Pages"))
        try FileManager.default.createDirectory(atPath: home + "/Applications/Store.app/Contents/_MASReceipt", withIntermediateDirectories: true)
        try app("Safari", id("com.apple.Safari"))
        try app("Brewed", id("com.example.brewed"))
        try app("Brewed", id("com.example.copy"), in: "OtherApplications")
        try app("Own", id("com.example.own"))
        let path = try catalog([cask("macup-brewed", #""1""#, #"["Brewed.app"]"#)])
        let run = try makeRun(apps: "\(home)/Applications:\(home)/OtherApplications")
        let found = Updates.installedApps(run, catalog: CaskCatalog.read(run, path))
        let origins = Dictionary(uniqueKeysWithValues: found.apps.map { ($0.path, $0.origin) })
        XCTAssertEqual(origins, [home + "/Applications/Brewed.app": .homebrew, home + "/OtherApplications/Brewed.app": .own,
                                 home + "/Applications/Own.app": .own, home + "/Applications/Safari.app": .apple, home + "/Applications/Store.app": .appStore])
    }

    /// Nix and home-manager link apps, or a whole folder of them.
    func testLinkedAppsCount() throws {
        try app("Linked", version("1.0"), in: "store")
        try app("Inside", version("1.0"), in: "store/folder")
        try FileManager.default.createDirectory(atPath: home + "/Applications", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: home + "/Applications/Linked.app", withDestinationPath: home + "/store/Linked.app")
        try FileManager.default.createSymbolicLink(atPath: home + "/Applications/Nix", withDestinationPath: home + "/store/folder")
        XCTAssertEqual(Updates.installedApps(try makeRun()).apps.map(\.path), [home + "/Applications/Nix/Inside.app", home + "/Applications/Linked.app"])
    }

    func testAnUnreadableFolderIsNamedAndAMissingOneIsNot() throws {
        try app("Own", version("1.0"))
        let locked = home + "/Locked"
        try FileManager.default.createDirectory(atPath: locked, withIntermediateDirectories: true)
        chmod(locked, 0)
        defer { chmod(locked, 0o755) }
        let found = Updates.installedApps(try makeRun(apps: "\(home)/Applications:\(locked):\(home)/None"))
        XCTAssertEqual(found.apps.map(\.name), ["Own"])
        XCTAssertEqual(found.unreadable, [locked])
    }

    func testCaskInstalledInSecondAppFolderIsBrewed() throws {
        try app("Renamed", version("1.0"), in: "User/Applications")
        let path = try catalog([cask("macup-renamed", #""1""#, #"["Original.app",{"target":"Renamed.app"}]"#)])
        let run = try makeRun(apps: "\(home)/Applications:\(home)/User/Applications")
        let catalog = try XCTUnwrap(CaskCatalog.read(run, path))
        XCTAssertTrue(catalog.installed(home + "/User/Applications/Renamed.app", id: ""))
    }

    func testBrewedAppsGoByTheNameHomebrewInstallsThemUnder() throws {
        let path = try catalog([cask("macup-brewed", #""1""#, #"["Brewed.app"]"#), cask("macup-renamed", #""1""#, #"["Source.app",{"target":"Renamed.app"}]"#),
                                cask("macup-beta@beta", #""1""#, #"["Beta.app"]"#), cask("macup-own", #""1""#, #"["Own.app"]"#)])
        XCTAssertEqual(try XCTUnwrap(CaskCatalog.read(makeRun(), path)).brewed, Set(["Brewed.app", "Renamed.app", "Beta.app"].map { home + "/Applications/" + $0 }))
    }

    func testAnInstallerOwnsTheAppFilesItsUninstallDeletes() throws {
        let path = try catalog([
            #"{"token":"macup-brewed","name":["Logitech Options+"],"artifacts":[{"installer":[{"script":{}}]},{"uninstall":[{"quit":["com.logi.optionsplus","com.logi.optionsplus.updater"],"delete":["/Applications/logioptionsplus.app","/Library/Logi"]}]}]}"#,
            #"{"token":"macup-renamed","name":["Zoom"],"artifacts":[{"pkg":["zoom.pkg"]},{"uninstall":[{"delete":["/Applications/zoom.us.app","/Library/Audio/ZoomHelper.app"]}]}]}"#,
            #"{"token":"macup-other","name":["Other"],"artifacts":[{"pkg":["other.pkg"]},{"uninstall":[{"delete":"/Applications/NotInstalled.app"}]}]}"#,
        ])
        let catalog = try XCTUnwrap(CaskCatalog.read(makeRun(), path))
        XCTAssertTrue(catalog.installed("/Applications/logioptionsplus.app", id: "com.logi.optionsplus"))
        XCTAssertTrue(catalog.installed("/Applications/zoom.us.app", id: "us.zoom.xos"), "the cask names no bundle id")
        XCTAssertFalse(catalog.installed("/Applications/ZoomHelper.app", id: "us.zoom.helper"), "not in the apps folder")
        XCTAssertFalse(catalog.installed("/Applications/NotInstalled.app", id: "com.example.other"))
        XCTAssertFalse(catalog.installed("/Applications/Other.app", id: "com.logi.optionsplus"))
    }

    func testExplicitAppArtifactDoesNotClaimAnotherCopyWithTheCaskTitle() throws {
        let path = try catalog([
            #"{"token":"macup-beta@beta","name":["Alfred"],"artifacts":[{"app":["Alfred 5.app"]},{"uninstall":[{"quit":"com.runningwithcrayons.Alfred"}]}]}"#,
        ])
        let catalog = try XCTUnwrap(CaskCatalog.read(makeRun(), path))
        XCTAssertTrue(catalog.installed(home + "/Applications/Alfred 5.app", id: "com.runningwithcrayons.Alfred"))
        XCTAssertFalse(catalog.installed(home + "/Applications/Alfred.app", id: "com.runningwithcrayons.Alfred"))
    }

    func testInstalledPackageNeedsBothNameAndBundleID() throws {
        let path = try catalog([
            #"{"token":"macup-brewed","name":["Pkg"],"artifacts":[{"pkg":["Pkg.pkg"]},{"uninstall":[{"quit":["com.example.pkg"]}]}]}"#,
            #"{"token":"macup-renamed","name":["Script"],"artifacts":[{"installer":[{"script":{}}]},{"uninstall":[{"quit":"com.example.script"}]}]}"#,
        ])
        let catalog = try XCTUnwrap(CaskCatalog.read(makeRun(), path))
        XCTAssertTrue(catalog.installed(home + "/Applications/Pkg.app", id: "com.example.pkg"))
        XCTAssertTrue(catalog.installed(home + "/Applications/Script.app", id: "com.example.script"), "a cask with its own installer names no app either")
        XCTAssertFalse(catalog.installed(home + "/Applications/Pkg.app", id: "com.example.other"))
        XCTAssertFalse(catalog.installed(home + "/Applications/Other.app", id: "com.example.pkg"))
    }

    func testWhatTheCatalogSaysAboutAnApp() throws {
        let path = try catalog([
            cask("macup-old", #""2.0,abc""#, #"["MacupOld.app"]"#), cask("macup-old@beta", #""3.0""#, #"["MacupOld.app"]"#),
            cask("macup-new", #""2.0""#, #"["MacupNew.app"]"#), cask("macup-twin", #""2.0""#, #"["MacupTwin.app"]"#),
            cask("macup-twin-two", #""7.0""#, #"["MacupTwin.app"]"#), cask("macup-cafe", #""1.10""#, #"["Macup Café.app"]"#),
            cask("macup-number", "4", #"["MacupNumber.app"]"#), cask("macup-long", #""100000000000000000000.0""#, #"["MacupLong.app"]"#),
            cask("macup-latest", #""latest""#, #"["MacupLatest.app"]"#), cask("macup-string", #""2.0""#, #""Xylophone.app""#),
            cask("macup-none", "null", "null"), cask("macup-folder", #""2.0""#, #"["Folder 2.0/MacupFolder.app"]"#),
        ])
        let catalog = try XCTUnwrap(CaskCatalog.read(makeRun(), path))
        func answer(_ name: String, _ version: String) -> AppAnswer { catalog.answer(InstalledApp(name: name, path: "", version: version)) }
        XCTAssertEqual(answer("MacupOld", "1.0"), .outdated(to: "2.0", via: .cask))
        XCTAssertEqual(answer("MacupNew", "2.0"), .current(via: .cask))
        XCTAssertEqual(answer("MacupNew", "2.0.0 (12)"), .current(via: .cask), "zeros at the end are no difference")
        XCTAssertEqual(answer("MacupNew", "2"), .current(via: .cask))
        XCTAssertEqual(answer("MacupNew", "2.1"), .unknown(.olderSource), "a catalog behind the app knows nothing about newer versions")
        XCTAssertEqual(answer("MacupTwin", "1.0"), .unknown(.severalCasks))
        XCTAssertEqual(answer("Macup Cafe\u{301}", "1.9 (7)"), .outdated(to: "1.10", via: .cask), "the disk may hold é as two characters")
        XCTAssertEqual(answer("MacupNumber", "3"), .outdated(to: "4", via: .cask))
        XCTAssertEqual(answer("MacupLong", "99999999999999999999.1"), .outdated(to: "100000000000000000000.0", via: .cask))
        XCTAssertEqual(answer("MacupLatest", "1.0"), .unknown(.noCatalogVersion))
        XCTAssertEqual(answer("MacupFolder", "1.0"), .outdated(to: "2.0", via: .cask))
        XCTAssertEqual(answer("MacupGone", "1.0"), .unknown(.notInCatalog))
        XCTAssertEqual(answer("MacupNew", ""), .unknown(.noVersion))
    }

    /// A pkg may also install an app with a version of its own: Anaconda 2026.07 comes with Anaconda-Navigator 2.7.
    func testACaskIsAlsoFoundByTheOneAppFileItDeletes() throws {
        func deleting(_ token: String, _ version: String, _ files: String) -> String {
            #"{"token":"\#(token)","name":["\#(token)"],"version":"\#(version)","artifacts":[{"uninstall":[{"delete":\#(files)}]},{"pkg":["x.pkg"]}]}"#
        }
        let path = try catalog([
            deleting("zoom", "7.2.5.90525", #"["/Applications/zoom.us.app","/Library/Audio/Zoom"]"#), deleting("zoom-two", "7.2.5.90525", #""/Applications/zoom.us.app""#),
            deleting("zoom@beta", "7.9", #""/Applications/zoom.us.app""#), deleting("anaconda", "2026.07", #""/Applications/Navigator.app""#),
            deleting("office", "16.1", #"["/Applications/Excel.app","/Applications/Shim.app"]"#), deleting("drive", "4.1", #""/Applications/Drive/Uninstaller.app""#),
        ])
        let catalog = try XCTUnwrap(CaskCatalog.read(makeRun(), path))
        func answer(_ name: String, _ version: String, build: String = "") -> AppAnswer { catalog.answer(InstalledApp(name: name, path: "", version: version, build: build)) }
        XCTAssertEqual(answer("zoom.us", "7.2.4 (90001)", build: "7.2.4.90001"), .outdated(to: "7.2.5.90525", via: .cask))
        XCTAssertEqual(answer("zoom.us", "7.2.5 (90525)", build: "7.2.5.90525"), .current(via: .cask), "the catalog has the build")
        XCTAssertEqual(answer("Navigator", "2.7"), .unknown(.otherNumbering))
        XCTAssertEqual(answer("Excel", "16.0"), .unknown(.notInCatalog), "one of several apps")
        XCTAssertEqual(answer("Uninstaller", "4.0"), .unknown(.notInCatalog), "not directly in the apps folder")
    }

    /// A bundle id counts only with the cask's own name: some casks quit other apps too.
    func testACaskIsAlsoFoundByItsNameAndBundleID() throws {
        func quitting(_ token: String, _ version: String, _ artifact: String, _ quit: String) -> String {
            #"{"token":"\#(token)","name":["\#(token)"],"version":"\#(version)","artifacts":[{"uninstall":[{"launchctl":"x"},{"quit":\#(quit)}]},\#(artifact)]}"#
        }
        let path = try catalog([
            quitting("Installer", "2.0", #"{"pkg":["Installer.pkg"]}"#, #"["com.example.helper","com.example.installer"]"#),
            quitting("Driver", "9.0", #"{"pkg":["Driver.pkg"]}"#, #""com.example.other""#),
            quitting("twin", "3.0", #"{"app":["Twin.app"]}"#, #""com.example.twin""#), quitting("twin-two", "7.0", #"{"app":["Twin.app"]}"#, #""com.example.two""#),
        ])
        let catalog = try XCTUnwrap(CaskCatalog.read(makeRun(), path))
        func answer(_ name: String, _ id: String) -> AppAnswer { catalog.answer(InstalledApp(name: name, path: "", id: id, version: "1.0")) }
        XCTAssertEqual(answer("Installer", "com.example.installer"), .outdated(to: "2.0", via: .cask))
        XCTAssertEqual(answer("Installer", "com.example.another"), .unknown(.notInCatalog))
        XCTAssertEqual(answer("Other", "com.example.other"), .unknown(.notInCatalog))
        XCTAssertEqual(answer("Twin", "com.example.twin"), .outdated(to: "3.0", via: .cask))
        XCTAssertEqual(answer("Twin", "com.example.none"), .unknown(.severalCasks))
    }

    /// Homebrew adopts an app under the cask's own name in /Applications; anywhere else it would install a second copy.
    func testWhichCaskCanAdoptAnApp() throws {
        let twin = { (token: String, quit: String) in #"{"token":"\#(token)","version":"2","artifacts":[{"uninstall":[{"quit":"\#(quit)"}]},{"app":["Twin.app"]}]}"# }
        let path = try catalog([cask("plain", #""2""#, #"["Plain.app"]"#), cask("renamed", #""2""#, #"["Renamed.app",{"target":"Other.app"}]"#),
                                #"{"token":"off","version":"2","disabled":true,"artifacts":[{"app":["Off.app"]}]}"#, twin("twin", "com.example.twin"), twin("twin-two", "com.example.two"),
                                #"{"token":"pkg","name":["Pkg"],"version":"2","artifacts":[{"uninstall":[{"quit":"com.example.pkg"}]},{"pkg":["Pkg.pkg"]}]}"#])
        let catalog = try XCTUnwrap(CaskCatalog.read(makeRun(), path))
        func token(_ name: String, _ id: String = "", in folder: String = "/A") -> String? {
            catalog.adopting(InstalledApp(name: name, path: "\(folder)/\(name).app", id: id), in: "/A")
        }
        XCTAssertEqual(token("Plain"), "plain")
        XCTAssertNil(token("Plain", in: "/A/Suite"))
        XCTAssertEqual(token("Twin", "com.example.two"), "twin-two")
        for name in ["Renamed", "Off", "Twin", "None"] { XCTAssertNil(token(name), name) }
        XCTAssertNil(token("Pkg", "com.example.pkg"))
    }

    func testAnUpdateSaysWhichSourceKnewIt() {
        XCTAssertEqual(UpdateItem(source: "app", name: "A", from: "1", to: "2", path: "/A.app", via: "sparkle").json,
                       #"{"source":"app","name":"A","from":"1","to":"2","path":"/A.app","via":"sparkle"}"#)
        XCTAssertEqual(UpdateItem(source: "macos", name: "A").json, #"{"source":"macos","name":"A"}"#)
    }

    func feed(_ name: String) throws -> Appcast { try XCTUnwrap(Appcast.parse(Data(Checkout.fixture("AppsTests-appcast-\(name).xml").utf8))) }

    func answer(_ feed: Appcast, _ build: String, _ version: String = "1.0", system: String = "14.5", arm: Bool = true) -> AppAnswer {
        feed.answer(InstalledApp(name: "App", path: "", version: version, build: build), system: system, arm: arm)
    }

    func testTheNewestItemOfAFeedWhereverItStands() throws {
        let feed = try feed("normal")
        XCTAssertEqual(answer(feed, "100"), .outdated(to: "2.0", via: .sparkle))
        XCTAssertEqual(answer(feed, "200", "2.0"), .current(via: .sparkle))
        XCTAssertEqual(answer(feed, "201", "2.0.1"), .unknown(.olderFeed))
        XCTAssertEqual(answer(feed, "199", "2.0 (199)"), .outdated(to: "2.0 (200)", via: .sparkle), "the same version rebuilt")
        XCTAssertEqual(answer(feed, ""), .unknown(.noVersion))
    }

    func testBetasAreForThoseWhoHaveOne() throws {
        let feed = try feed("beta")
        XCTAssertEqual(answer(feed, "100"), .outdated(to: "2.0", via: .sparkle))
        XCTAssertEqual(answer(feed, "200", "2.0"), .current(via: .sparkle))
        XCTAssertEqual(answer(feed, "250", "2.5"), .outdated(to: "3.0", via: .sparkle))
    }

    func testItemsForAnotherMacAreSkipped() throws {
        let feed = try feed("newer-macos")
        XCTAssertEqual(answer(feed, "100"), .outdated(to: "3.0", via: .sparkle))
        XCTAssertEqual(answer(feed, "100", arm: false), .outdated(to: "2.0", via: .sparkle))
        XCTAssertEqual(answer(feed, "100", system: "99.0.0"), .outdated(to: "4.0", via: .sparkle))
        XCTAssertEqual(answer(feed, "100", system: "12.6", arm: false), .unknown(.noFeedVersion))
    }

    func testFallbackOnlySkipsVersionsKnownToBeIncompatible() {
        var feed = Appcast(items: [.init(version: "200", short: "2.0 (200)", hardware: "arm64")])
        XCTAssertTrue(feed.excludes("2.0.0", system: "14", arm: false))
        XCTAssertFalse(feed.excludes("2.1", system: "14", arm: false))
        feed.items.append(.init(version: "201", short: "2.0"))
        XCTAssertFalse(feed.excludes("2.0", system: "14", arm: false))
    }

    func testABrokenFeedIsNoFeed() {
        XCTAssertNil(Appcast.parse(Data(Checkout.fixture("AppsTests-appcast-broken.xml").utf8)))
        XCTAssertNil(Appcast.parse(Data("<html><body>Sign in to this Wi-Fi</body></html>".utf8)), "a page without items")
        XCTAssertNil(Appcast.parse(Data()))
    }

    /// The order of SUStandardVersionComparator.
    func testBuildsAreComparedAsSparkleDoes() {
        for (new, old) in [("1.10", "1.9"), ("1.0", "1.0b2"), ("1.0b10", "1.0b2"), ("1.0.1", "1.0"), ("2.0b1", "1.0"), ("1.0rc1", "1.0b1")] {
            XCTAssertTrue(Appcast.isNewer(new, than: old), "\(new) after \(old)")
            XCTAssertFalse(Appcast.isNewer(old, than: new), "\(old) before \(new)")
        }
        for (one, other) in [("1.0", "1.0.0"), ("1.0-5", "1.0"), ("1.0b2", "1.0.0b2")] {
            XCTAssertFalse(Appcast.isNewer(one, than: other) || Appcast.isNewer(other, than: one), "\(one) is \(other)")
        }
    }

    func testWhereAnElectronAppLooksForUpdates() {
        func url(_ text: String) -> String { ElectronFeed(text).url }
        XCTAssertEqual(ElectronFeed("provider: generic\nurl: https://example.com/app\nchannel: latest\n"), ElectronFeed(url: "https://example.com/app/latest-mac.yml", source: .electron))
        XCTAssertEqual(url("provider: 'generic'\r\nurl: \"https://example.com/app/\"\r\nchannel: beta\r\n"), "https://example.com/app/beta-mac.yml")
        XCTAssertEqual(url("provider: generic\nurl: http://example.com\n"), "http://example.com/latest-mac.yml", "refused later, and said")
        XCTAssertEqual(ElectronFeed("owner: some-one\nrepo: my.app_2\nprovider: github\n").source, .github)
        for other in ["", "provider: s3\nbucket: example\n", "provider: github\nowner: example\n", "provider: github\nowner: ../a\nrepo: b?c\n",
                      "provider: github\nhost: git.example.com\nowner: a\nrepo: b\n", "provider: generic\n", "nested:\n  provider: generic\n  url: https://example.com\n"] {
            XCTAssertEqual(url(other), "", other)
        }
    }

    func testTheVersionAnElectronFeedGives() {
        let feed = ElectronFeed(url: "", source: .github)
        func answer(_ newest: String, _ version: String) -> AppAnswer { feed.answer(InstalledApp(name: "App", path: "", version: version), newest: newest) }
        XCTAssertEqual(ElectronFeed.version(Data(Checkout.fixture("AppsTests-latest-mac.yml").utf8)), "2.0.0")
        for broken in ["", "<html>version: 1</html>", "files:\n  - version: 2.0\n", "version: latest\n"] { XCTAssertNil(ElectronFeed.version(Data(broken.utf8)), broken) }
        XCTAssertEqual(answer("2.0.0", "1.9.9"), .outdated(to: "2.0.0", via: .github))
        XCTAssertEqual(answer("2.0.0", "2.0.0 (77)"), .current(via: .github))
        XCTAssertEqual(answer("2.0.0+123", "2.0.0"), .current(via: .github))
        XCTAssertEqual(answer("2.0.0-beta.3+build-1", "2.0.0-beta.3+build-2"), .current(via: .github))
        XCTAssertEqual(answer("2.0.0+1", "2.0.0-beta.3+2"), .outdated(to: "2.0.0+1", via: .github))
        XCTAssertEqual(answer("2.0.0", "2.0.0-beta.3"), .outdated(to: "2.0.0", via: .github), "a beta comes before its release")
        XCTAssertEqual(answer("2.0.0-beta.10", "2.0.0-beta.9"), .outdated(to: "2.0.0-beta.10", via: .github))
        XCTAssertEqual(answer("2.0.0", "2.1.0-beta.1"), .unknown(.olderFeed))
        XCTAssertEqual(answer("2.0.0", ""), .unknown(.noVersion))
    }

    func testABrokenCatalogIsNoAnswer() throws {
        for broken in ["{}", "\"\"", #"{"a":1}"#, #"[{"version":"1"}]"#, #"[{"token":"x","artifacts":[["app"]]}]"#, #"[{"token":"x","artifacts":[{"app":{"a":1}}]}]"#, "["] {
            XCTAssertNil(CaskCatalog.read(try makeRun(), try write(broken, "cask.json")), broken)
        }
        XCTAssertNotNil(CaskCatalog.read(try makeRun(), try write("[]", "cask.json")))
    }

    func testCatalogDownloadKeepsValidCacheAndIgnoresStaleNewFile() throws {
        let run = try makeRun()
        let cached = "Library/Caches/macup/cask.json"
        let previous = "[" + cask("old", #""2""#, #"["Old.app"]"#) + "]"
        let replacement = "[" + cask("new", #""3""#, #"["New.app"]"#) + "]"
        let cachePath = try write(previous, cached)
        let script = try write("""
            #!/bin/bash
            while [ $# -gt 0 ]; do
                if [ "$1" = -o ]; then target=$2; shift; fi
                shift
            done
            [ ! -f "$HOME/replacement" ] || cp "$HOME/replacement" "$target"
            exit 0
            """, "bin/curl")
        chmod(script, 0o755)
        try write(replacement, cached + ".new")
        XCTAssertNotNil(CaskCatalog.download(run)?.casks["Old.app"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: cachePath + ".new"))
        for invalid in ["not JSON", "[]", #"[{"token":"x"}]"#] {
            try write(invalid, "replacement")
            XCTAssertNotNil(CaskCatalog.download(run)?.casks["Old.app"])
            XCTAssertEqual(try String(contentsOfFile: cachePath, encoding: .utf8), previous)
        }
        try write(replacement, "replacement")
        XCTAssertNotNil(CaskCatalog.download(run)?.casks["New.app"])
        XCTAssertEqual(try String(contentsOfFile: cachePath, encoding: .utf8), replacement)
    }

    func testCatalogRefusesAnErroredBrewList() throws {
        try write("#!/bin/bash\nexit 1\n", "bin/brew")
        let path = try catalog([cask("old", #""2""#, #"["Old.app"]"#)])
        XCTAssertNil(CaskCatalog.read(try makeRun(), path))
    }

    /// Info.plist values that are no strings, as 2.9's Python printed them.
    func testVersionsThatAreNotText() throws {
        try app("Bool", "<key>CFBundleShortVersionString</key><true/>")
        try app("Real", "<key>CFBundleShortVersionString</key><real>2.0</real>")
        try write("not a plist", "Applications/Text.app/Contents/Info.plist")
        XCTAssertEqual(Updates.installedApps(try makeRun()).apps.map(\.version), ["True", "2.0", ""])
    }

    func testEachAppIsInTheJSON() throws {
        let run = try makeRun()
        run.apps = [(InstalledApp(name: "Old", path: "/A/Old.app", id: "com.example.old", version: "1.0"), .outdated(to: "2.0", via: .cask)),
                    (InstalledApp(name: "New", path: "/A/New.app", version: "2.0"), .current(via: .cask)),
                    (InstalledApp(name: "Odd \"one\"", path: "/A/Odd.app"), .unknown(.noVersion)),
                    (InstalledApp(name: "Mine", path: "/A/Mine.app", version: "3", origin: .homebrew), nil)]
        let updates = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(run.updatesJSON.utf8)) as? [String: Any])
        XCTAssertEqual(updates["apps"] as? NSArray, [
            ["name": "Old", "path": "/A/Old.app", "id": "com.example.old", "version": "1.0", "origin": "own", "state": "outdated", "to": "2.0", "via": "cask"],
            ["name": "New", "path": "/A/New.app", "version": "2.0", "origin": "own", "state": "current", "via": "cask"],
            ["name": "Odd \"one\"", "path": "/A/Odd.app", "origin": "own", "state": "unknown", "reason": "no_version"],
            ["name": "Mine", "path": "/A/Mine.app", "version": "3", "origin": "homebrew"],
        ] as NSArray)
    }
}
