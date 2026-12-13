@testable import MacupCore
import XCTest

/// check.creative's Video & photo lines: measured only, each with the tool's own way to clear it where one is known.
final class CreativeTests: AIChatsTestCase {
    func creativeRun() throws -> Run {
        try "".write(toFile: home + "/.config/macup/config", atomically: true, encoding: .utf8)
        let env = try Env(["HOME": home, "PATH": home + "/bin:/usr/bin:/bin", "MACUP_PATH": "keep", "MACUP_APPS": home + "/Apps", "TMPDIR": home + "/tmp/"])
        let arguments = try Arguments.parse(["check"])
        let settings = Settings(config: Config(env: env), env: env, cliSkip: arguments.cliSkip, cliOnly: arguments.cliOnly, cliEnable: arguments.cliEnable,
                                cliLevel: arguments.level)
        let out = Output(i18n: I18n(lang: .en, translations: [:]), colors: .off, fd: open(home + "/out.txt", O_WRONLY | O_CREAT | O_TRUNC, 0o644))
        return Run(env: env, arguments: arguments, settings: settings, shell: Shell(env: env), out: out,
                   report: Report(path: home + "/report.md", body: home + "/body"), lock: RunLock(dir: home + "/lock", held: false), started: Date(), previous: "")
    }

    func creative(atLeast: Int64 = 0) throws -> (printed: String, run: Run) {
        let run = try creativeRun()
        Checks.creative(run, atLeast: atLeast)
        return (printed(run), run)
    }

    let media = String(repeating: "x", count: 64 * 1024)

    func testFinalCutProxiesAndOptimizedMediaCountWithRenderFiles() throws {
        folder("Apps/Final Cut Pro.app")
        let event = home + "/Movies/Trip.fcpbundle/Day 1"
        write(event + "/Render Files/High Quality Media/r.mov", media)
        write(event + "/Transcoded Media/Proxy Media/p.mov", media)
        write(event + "/Original Media/o.mov", media + media + media)
        let (printed, run) = try creative()
        let expected = Size.hum(run.kbl(event + "/Render Files\n" + event + "/Transcoded Media"))
        XCTAssertTrue(printed.contains("Final Cut Pro render files and proxies: \(expected) — Final Cut: File → Delete Generated Library Files"), printed)
    }

    func testCapCutCacheIsMeasuredWhenCapCutIsInstalled() throws {
        write("Movies/CapCut/User Data/Cache/effect/e.bin", media)
        XCTAssertFalse(try creative().printed.contains("CapCut"), "no CapCut app: its folder is not read")
        folder("Apps/CapCut.app")
        let (printed, run) = try creative()
        XCTAssertTrue(printed.contains("CapCut cache: \(Size.hum(run.kb(home + "/Movies/CapCut/User Data/Cache")))"), printed)
    }

    func testHyperFramesCachesPointAtItsOwnCleanCommand() throws {
        write(".cache/hyperframes/history/p/blobs/b", media)
        write("tmp/hyperframes-extract-cache-\(getuid())/x", media)
        let (printed, run) = try creative()
        let expected = Size.hum(run.kbl(home + "/.cache/hyperframes\n" + home + "/tmp/hyperframes-extract-cache-\(getuid())"))
        XCTAssertTrue(printed.contains("HyperFrames caches: \(expected) — see what it can remove: npx hyperframes clean --global --dry-run"), printed)
    }

    func testSmallCachesStaySilent() throws {
        folder("Apps/CapCut.app")
        write("Movies/CapCut/User Data/Cache/e", media)
        write(".cache/hyperframes/x", media)
        let printed = try creative(atLeast: 102_400).printed
        XCTAssertFalse(printed.contains("CapCut") || printed.contains("HyperFrames"), printed)
    }
}
