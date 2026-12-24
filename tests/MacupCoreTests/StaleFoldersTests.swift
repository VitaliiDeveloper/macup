@testable import MacupCore
import XCTest

/// clean.stale_node_modules: a node_modules folder follows the rules of every build folder.
final class StaleFoldersTests: AIChatsTestCase {
    func testMinorVersionsKeepTheirOwnNewestPatch() throws {
        let versions = home + "/.pyenv/versions"
        for version in ["3.1.8", "3.1.9", "3.10.1"] { folder(".pyenv/versions/" + version) }
        XCTAssertEqual(Cleaners.olderVersions(try makeRun(), versions, 2, pins: "", minorPins: ""), [versions + "/3.1.8"])
    }

    func testPinFilesWithoutTrailingNewlinesStaySeparate() throws {
        write(".pyenv/version", "3.10.1")
        write(".tool-versions", "3.11.2")
        let run = try makeRun()
        let pins = try XCTUnwrap(Cleaners.pinSources(run))
        XCTAssertTrue(pins.contains("3.10.1\n3.11.2"))
        folder(".rbenv/version")
        XCTAssertNil(Cleaners.pinSources(run))
        XCTAssertTrue(run.out.warnings.contains { $0.contains("could not read") && $0.contains(".rbenv/version") })
    }

    func stale(_ project: String, packageJSON: Bool = true, committed: Bool = false) {
        let folder = home + "/Projects/" + project
        write(folder + "/node_modules/left-pad/index.js")
        if packageJSON { write(folder + "/package.json", "{}") }
        if committed {
            for arguments in [["init", "-q"], ["add", "."], ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "a"]] {
                let git = Process()
                git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
                git.arguments = ["-C", folder] + arguments
                git.environment = ["HOME": home, "GIT_CONFIG_NOSYSTEM": "1", "PATH": "/usr/bin:/bin"]
                git.standardOutput = FileHandle.nullDevice
                try? git.run()
                git.waitUntilExit()
            }
        }
        age(folder, days: 200)
    }

    func testOnlyARebuildableUntrackedNodeModulesIsStale() throws {
        stale("plain")
        stale("vendored", packageJSON: false)
        stale("committed", committed: true)
        let run = try makeRun(config: "enable = clean.stale_node_modules\n")
        Cleaners.staleBuildFolders(run)
        XCTAssertEqual(run.candidates.list.map(\.paths), [home + "/Projects/plain/node_modules\n"])
        XCTAssertFalse(run.safePaths.allows(home + "/Projects/vendored/node_modules"), "the last check before rm asks for package.json too")
    }

    /// A --pick key from an earlier check names the items it showed: a version that became older since makes it gone.
    /// The same scan twice gives the same key.
    func testKeysNameTheItemsShown() throws {
        func key(_ register: (Run) -> Void) throws -> String {
            let run = try makeRun(config: "enable = clean.stale_node_modules\n")
            register(run)
            return run.candidates.list.first?.key ?? ""
        }
        for version in ["v20.1.0", "v20.2.0", "v20.3.0"] { write(".nvm/versions/node/\(version)/bin/node", String(repeating: "x", count: 2048)) }
        let versions = try key(Cleaners.oldVersions)
        XCTAssertEqual(try key(Cleaners.oldVersions), versions, "nothing changed: the same key")
        write(".nvm/versions/node/v20.4.0/bin/node")
        XCTAssertNotEqual(try key(Cleaners.oldVersions), versions)
        write(".local/bin/agy.1.0.old", String(repeating: "x", count: 2048))
        let agy = try key(Cleaners.aiTools)
        write(".local/bin/agy.1.1.old")
        XCTAssertEqual(try key(Cleaners.aiTools), agy, "an AI tool's leftovers change with time alone and meet the same rule: their key stays")
        try FileManager.default.removeItem(atPath: home + "/.local")
        stale("one")
        let modules = try key(Cleaners.staleBuildFolders)
        XCTAssertEqual(try key(Cleaners.staleBuildFolders), modules)
        stale("two")
        XCTAssertNotEqual(try key(Cleaners.staleBuildFolders), modules)
    }

    /// A program running from an older version (an MCP server under nvm's node 20.1.0) keeps it.
    func testAnOldVersionSomethingRunsFromStays() throws {
        for version in ["v20.1.0", "v20.2.0"] { write(".nvm/versions/node/\(version)/bin/node", String(repeating: "x", count: 2048)) }
        write("open-files", PythonPath.realpath(home) + "/.nvm/versions/node/v20.1.0/bin/node\n")
        let run = try makeRun(["clean"])
        Cleaners.oldVersions(run)
        XCTAssertEqual(run.candidates.list.count, 1)
        Cleanup.execute(run, 0)
        XCTAssertEqual(run.outcomes.first?.outcome, .skipped)
        XCTAssertTrue(exists(home + "/.nvm/versions/node/v20.1.0/bin/node"))
    }
}
