@testable import MacupCore
import XCTest

final class BusyTests: XCTestCase {
    /// open_in as 2.9's bash ran it over lsof_snap, with a fake lsof printing each case's output; unlike 2.9, the folder itself
    /// open (a working folder) counts too.
    func testOpenInIsBash() throws {
        let home = (NSTemporaryDirectory() as NSString).resolvingSymlinksInPath + "/macup-busy-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: home + "/bin", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: home) }
        try "#!/bin/bash\ncat \"$HOME/lsof.out\"\n".write(toFile: home + "/bin/lsof", atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home + "/bin/lsof")
        let cases: [(lsof: String, folders: String, open: Bool)] = [
            ("p1\ncXcode\nn/x/Cache/a/b\n", "/x/Cache", true), ("p1\ncXcode\nn/x/Cache\n", "/x/Cache", true), ("p1\ncXcode\nn/x/Cache2\n", "/x/Cache", false), ("p1\ncmds\nn/x/Cache/a\n", "/x/Cache", false),
            ("p1\ncmds\nn/x/Cache/a\np2\ncApp\nn/y\n", "/x/Cache", false), ("p1\ncmds\nn/y\np2\ncApp\nn/x/Cache/z", "/x/Cache", true), ("", "/x/Cache", true),
            ("p1\ncApp\n", "/x/Cache", false), ("p1\ncApp\nn/x/Cache2/a\n", "/x/Cache", false), ("p1\ncApp\nn/x/Cache/a\n", "/a\n\n/x/Cache", true),
            ("p1\ncApp\nn/x/Cache/a\n", "", false), ("p1\ncmds_stores\nn/x/Cache/q\n", "/x/Cache", false), ("p1\ncmdsX\nn/x/Cache/q\n", "/x/Cache", true),
            ("p1\ncApp\nn/x/Caf\u{E9}/f\n", "/x/Caf\u{E9}", true), ("cmds\np1\nn/x/Cache/a\n", "/x/Cache", true), ("p1\ncApp\nfcwd\nn/z/n/x/Cache/a\n", "/x/Cache", true),
        ]
        let shell = Shell(env: try Env(["HOME": home, "PATH": "\(home)/bin:/usr/bin:/bin", "MACUP_PATH": "keep"]))
        for test in cases {
            try test.lsof.write(toFile: home + "/lsof.out", atomically: true, encoding: .utf8)
            XCTAssertEqual(Cleanup.openIn(shell, test.folders), test.open, "\(test)")
        }
        // lsof names files with links resolved: a home reached through a link is still found
        try FileManager.default.createDirectory(atPath: home + "/real/Cache", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: home + "/link", withDestinationPath: home + "/real")
        try "p1\ncApp\nn\(PythonPath.realpath(home))/real/Cache/a\n".write(toFile: home + "/lsof.out", atomically: true, encoding: .utf8)
        XCTAssertTrue(Cleanup.openIn(shell, home + "/link/Cache"))
        try FileManager.default.removeItem(atPath: home + "/bin/lsof")
        XCTAssertTrue(Cleanup.openIn(shell, "/x/Cache"), "no lsof: it cannot tell")
    }

    /// pgrep -f reads the pattern as an extended regular expression, as grep -E does.
    func testXcodeBusyTakesEveryXcodeApp() {
        func busy(_ line: String) -> Bool {
            let grep = Process()
            grep.executableURL = URL(fileURLWithPath: "/usr/bin/grep")
            grep.arguments = ["-qE", "--", Cleanup.busyPattern("xcode")]
            let input = Pipe()
            grep.standardInput = input
            try? grep.run()
            input.fileHandleForWriting.write(Data((line + "\n").utf8))
            try? input.fileHandleForWriting.close()
            grep.waitUntilExit()
            return grep.terminationStatus == 0
        }
        for line in ["/Applications/Xcode.app/Contents/MacOS/Xcode", "/Applications/Xcode-beta.app/Contents/MacOS/Xcode",
                     "/Applications/Xcode-16.2.0.app/Contents/MacOS/Xcode", "/Applications/Xcode_16.app/Contents/MacOS/Xcode -psn",
                     "/usr/bin/xcodebuild -scheme App"] {
            XCTAssertTrue(busy(line), line)
        }
        for line in ["/Applications/Xcode.app/Contents/Developer/usr/bin/actool", "/Applications/Xcode-beta.app/x/Contents/MacOS/Xcode", "/bin/zsh"] {
            XCTAssertFalse(busy(line), line)
        }
    }
}
