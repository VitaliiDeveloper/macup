@testable import MacupCore
import XCTest

/// clean.stale_node_modules: a node_modules folder follows the rules of every build folder.
final class StaleFoldersTests: AIChatsTestCase {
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
}
