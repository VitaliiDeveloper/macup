@testable import MacupCore
import XCTest

/// Which Playwright browser builds are offered: those no install listed in `ms-playwright/.links` names.
final class PlaywrightTests: XCTestCase {
    var home = "", registry = ""

    override func setUp() {
        home = (NSTemporaryDirectory() as NSString).resolvingSymlinksInPath + "/macup-playwright-\(UUID().uuidString)"
        registry = home + "/Library/Caches/ms-playwright"
        for build in ["chromium-1234", "chromium-1255", "chromium_headless_shell-1234", "chromium_headless_shell-1255", "ffmpeg-1011", "ffmpeg-1013",
                      "daemon", "mcp-chrome-1234", ".links"] {
            try? FileManager.default.createDirectory(atPath: registry + "/" + build, withIntermediateDirectories: true)
        }
        FileManager.default.createFile(atPath: registry + "/cli-update-check.json", contents: Data("{}".utf8))
    }

    override func tearDown() {
        _ = try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home + "/locked")
        try? FileManager.default.removeItem(atPath: home)
    }

    /// An install of Playwright: its package folder with browsers.json, and the link to it, as `playwright install` writes them.
    func install(_ name: String, _ browsers: String, at folder: String? = nil) {
        let package = folder ?? home + "/Code/\(name)/node_modules/playwright-core"
        try? FileManager.default.createDirectory(atPath: package, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: package + "/browsers.json", contents: Data(#"{"comment": "x", "browsers": [\#(browsers)]}"#.utf8))
        link(name, to: package)
    }

    func link(_ name: String, to target: String) {
        FileManager.default.createFile(atPath: registry + "/.links/" + name, contents: Data(target.utf8))
    }

    func unused() -> [String]? { Cleaners.unusedPlaywrightBuilds(registry)?.map { ($0 as NSString).lastPathComponent } }

    let pinned = #"{"name": "chromium", "revision": "1234", "installByDefault": true}, {"name": "chromium-headless-shell", "revision": "1234"}, {"name": "ffmpeg", "revision": "1011"}"#

    func testOffersOnlyBuildsNoLiveInstallNames() {
        install("app", pinned)
        XCTAssertEqual(unused(), ["chromium-1255", "chromium_headless_shell-1255", "ffmpeg-1013"], "the older builds stay: the project still uses them")
    }

    func testDeadLinksNameNothing() {
        install("app", pinned)
        link("gone-worktree", to: home + "/Code/removed/node_modules/playwright-core")
        link("gone-venv", to: home + "/.venv/lib/python3.14/site-packages/playwright/driver/package")
        XCTAssertEqual(unused(), ["chromium-1255", "chromium_headless_shell-1255", "ffmpeg-1013"])
    }

    func testWithOnlyDeadLinksEveryBuildIsUnused() {
        link("gone", to: home + "/Code/removed/node_modules/playwright-core")
        XCTAssertEqual(unused(), ["chromium-1234", "chromium-1255", "chromium_headless_shell-1234", "chromium_headless_shell-1255", "ffmpeg-1011", "ffmpeg-1013"],
                       "Playwright's own install removes them too; other folders stay")
    }

    func testTwoInstallsKeepTheirOwnBuilds() {
        install("app", pinned)
        install("other", #"{"name": "chromium", "revision": "1255"}, {"name": "ffmpeg", "revision": "1013"}"#)
        XCTAssertEqual(unused(), ["chromium_headless_shell-1255"])
    }

    func testRevisionOverrideFoldersAreNeverOffered() {
        for build in ["webkit-2000", "webkit-1800", "webkit_mac14_arm64_special-1900", "webkit_mac13_special-1800"] {
            try? FileManager.default.createDirectory(atPath: registry + "/" + build, withIntermediateDirectories: true)
        }
        install("app", pinned + #", {"name": "webkit", "revision": "2000", "revisionOverrides": {"mac14-arm64": "1900"}}"#)
        XCTAssertEqual(unused(), ["chromium-1255", "chromium_headless_shell-1255", "ffmpeg-1013", "webkit-1800"],
                       "Playwright's isBrowserDirectory never takes a <name>_<platform>_special folder either")
    }

    func testNoLinksFolderOffersNothing() {
        try? FileManager.default.removeItem(atPath: registry + "/.links")
        XCTAssertNil(unused(), "without the list of installs nothing tells which builds are used")
    }

    func testAnInstallThatCannotBeReadOffersNothing() {
        install("app", pinned)
        let broken = home + "/Code/broken/node_modules/playwright-core"
        try? FileManager.default.createDirectory(atPath: broken, withIntermediateDirectories: true)
        link("no-json", to: broken)
        XCTAssertNil(unused(), "a package folder without browsers.json")
        FileManager.default.createFile(atPath: broken + "/browsers.json", contents: Data("{not json".utf8))
        XCTAssertNil(unused(), "browsers.json that does not parse")
        FileManager.default.createFile(atPath: broken + "/browsers.json", contents: Data(#"{"browsers": "x"}"#.utf8))
        XCTAssertNil(unused(), "browsers.json of another shape")
    }

    func testAnInstallBehindAFolderMacupCannotOpenOffersNothing() {
        install("app", pinned)
        install("locked", pinned, at: home + "/locked/node_modules/playwright-core")
        XCTAssertNoThrow(try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: home + "/locked"))
        XCTAssertNil(unused(), "a privacy-protected folder is not a gone one")
    }

    func testAnInstallOnADiskThatIsNotConnectedOffersNothing() {
        install("app", pinned)
        link("ssd", to: "/Volumes/macup-test-\(UUID().uuidString)/Movies/edit/node_modules/playwright-core")
        XCTAssertNil(unused(), "the project comes back when the disk does")
    }
}
