@testable import MacupCore
import XCTest

final class ReviewedTrashTests: AIChatsTestCase {
    private var service: ReviewedTrash!
    private var scope: String { home + "/Downloads" }
    private var source: String { scope + "/a" }
    private var trash: String { home + "/.Trash" }

    override func setUpWithError() throws {
        try super.setUpWithError()
        let physical = try XCTUnwrap(realpath(home, nil))
        defer { free(physical) }
        home = String(cString: physical)
        service = ReviewedTrash(env: try Env(["HOME": home]))
        folder(".Trash")
        folder("Downloads/private")
        write(source, "example")
    }

    private func read(_ path: String) throws -> String {
        try String(contentsOfFile: path, encoding: .utf8)
    }

    private func writeExactName(_ path: String) {
        // Foundation can decompose Unicode in a path before creating the file.
        let file = open(path, O_CREAT | O_TRUNC | O_WRONLY, 0o600)
        XCTAssertGreaterThanOrEqual(file, 0)
        XCTAssertEqual(Darwin.write(file, "example", 7), 7)
        XCTAssertEqual(close(file), 0)
    }

    func testReviewAcrossInvocationsAndManualRestorePreserveExactNamesAndIdentity() throws {
        for name in ["a", " leading\tї\ntrailing ", "\u{301}xx"] {
            let path = scope + "/" + name
            writeExactName(path)
            var before = stat(), after = stat()
            XCTAssertEqual(lstat(path, &before), 0)
            let selection = try service.review(scope: scope, path: path)
            XCTAssertTrue(path.utf8.elementsEqual(selection.path.utf8))
            XCTAssertTrue(exists(path))
            let other = ReviewedTrash(env: try Env(["HOME": home]))
            let outcome = other.consume(selection.token)
            XCTAssertEqual(outcome.result, "trashed", outcome.reason ?? "")
            let destination = try XCTUnwrap(outcome.destination)
            XCTAssertTrue(destination.utf8.elementsEqual((trash + "/" + name).utf8))
            XCTAssertFalse(exists(path))
            XCTAssertEqual(other.consume(selection.token).result, "refused")
            XCTAssertEqual(renameatx_np(AT_FDCWD, destination, AT_FDCWD, path, UInt32(RENAME_EXCL)), 0)
            XCTAssertEqual(lstat(path, &after), 0)
            XCTAssertEqual(before.st_ino, after.st_ino)
            XCTAssertEqual(try read(path), "example")
            XCTAssertEqual(other.consume(selection.token).result, "refused")
        }
    }

    func testReviewRequiresTheStoredCaseAndUnicodeBytesOfTheLeaf() throws {
        for (name, alias) in [("MiXeDCase", "mixedcase"), ("café", "cafe\u{301}"), ("e\u{301}xample", "éxample")] {
            let path = scope + "/" + name
            writeExactName(path)
            XCTAssertThrowsError(try service.review(scope: scope, path: scope + "/" + alias))
            let selection = try service.review(scope: scope, path: path)
            let outcome = service.consume(selection.token)
            XCTAssertEqual(outcome.result, "trashed")
            let entries = try FileManager.default.contentsOfDirectory(atPath: trash)
            XCTAssertTrue(entries.contains { $0.utf8.elementsEqual(name.utf8) })
        }
    }

    func testUnauthenticatedTokensCannotSelectPathsAndOnlyAKeyPersists() throws {
        let selection = try service.review(scope: scope, path: source)
        var data = try XCTUnwrap(Data(base64Encoded: selection.token))
        XCTAssertNil(data.range(of: Data(source.utf8)))
        data[data.count / 2] ^= 1
        for invalid in [data.base64EncodedString(), "", "!", source, selection.token + "\n"] {
            let outcome = service.consume(invalid)
            XCTAssertEqual(outcome.path, "")
            XCTAssertEqual(outcome.reason, "invalid_token")
        }
        let state = service.env.stateDir
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: state), ["review-v1.key"])
        let key = state + "/review-v1.key"
        var info = stat()
        XCTAssertEqual(lstat(key, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o600)
        XCTAssertEqual(info.st_size, 32)
        XCTAssertThrowsError(try service.review(scope: state, path: key))
        XCTAssertEqual(chmod(key, 0o644), 0)
        XCTAssertEqual(service.consume(selection.token).reason, "key_unavailable")
        XCTAssertEqual(rename(key, key + ".saved"), 0)
        XCTAssertEqual(service.consume(selection.token).reason, "key_unavailable")
        XCTAssertFalse(exists(key))
        XCTAssertEqual(symlink(key + ".saved", key), 0)
        XCTAssertThrowsError(try service.review(scope: scope, path: source))
        XCTAssertEqual(try read(source), "example")
    }

    func testShortKeyWriteStaysPrivateAndNextReviewSucceeds() throws {
        let state = service.env.stateDir
        var interrupted = ReviewedTrash(env: service.env)
        interrupted.writeKey = { file, bytes, count in
            let written = Darwin.write(file, bytes, count / 2)
            XCTAssertEqual(written, 16)
            XCTAssertFalse(self.exists(state + "/review-v1.key"))
            return written
        }
        XCTAssertThrowsError(try interrupted.review(scope: scope, path: source)) { error in
            XCTAssertEqual(error as? ReviewedTrash.Failure, .keyUnavailable)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: state), [])
        let abandoned = state + "/review-v1.key." + UUID().uuidString
        write(abandoned, "interrupted")
        let retry = try service.review(scope: scope, path: source)
        XCTAssertEqual(service.consume(retry.token).result, "trashed")
        XCTAssertEqual(try read(abandoned), "interrupted")
    }

    func testOverlappingFirstReviewsUseTheSamePublishedKey() throws {
        let other = scope + "/other"
        write(other)
        var first = ReviewedTrash(env: service.env)
        var second: ReviewedTrash.Selection?
        first.writeKey = { file, bytes, count in
            second = try? self.service.review(scope: self.scope, path: other)
            return Darwin.write(file, bytes, count)
        }
        let selection = try first.review(scope: scope, path: source)
        let winner = try XCTUnwrap(second)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: service.env.stateDir), ["review-v1.key"])
        XCTAssertEqual(service.consume(winner.token).result, "trashed")
        XCTAssertEqual(service.consume(selection.token).result, "trashed")
    }

    func testMalformedReviewKeyIsNeverReplaced() throws {
        let path = service.env.stateDir + "/review-v1.key"
        for size in [0, 16, 31, 33] {
            let contents = String(repeating: "x", count: size)
            write(path, contents)
            XCTAssertEqual(chmod(path, 0o600), 0)
            XCTAssertThrowsError(try service.review(scope: scope, path: source)) { error in
                XCTAssertEqual(error as? ReviewedTrash.Failure, .keyUnavailable)
            }
            XCTAssertEqual(try read(path), contents)
        }
        XCTAssertEqual(try read(source), "example")
    }

    func testMalformedKeyPublishedDuringFirstReviewIsPreserved() throws {
        let path = service.env.stateDir + "/review-v1.key"
        var first = ReviewedTrash(env: service.env)
        first.writeKey = { file, bytes, count in
            self.write(path, "partial")
            XCTAssertEqual(chmod(path, 0o600), 0)
            return Darwin.write(file, bytes, count)
        }
        XCTAssertThrowsError(try first.review(scope: scope, path: source)) { error in
            XCTAssertEqual(error as? ReviewedTrash.Failure, .keyUnavailable)
        }
        XCTAssertEqual(try read(path), "partial")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: service.env.stateDir), ["review-v1.key"])
    }

    func testReviewRefusesUnsafeStateDirectoryAndLinks() throws {
        let state = service.env.stateDir
        try FileManager.default.createDirectory(atPath: state, withIntermediateDirectories: true)
        XCTAssertEqual(chmod(state, 0o777), 0)
        XCTAssertThrowsError(try service.review(scope: scope, path: source))
        XCTAssertEqual(chmod(state, 0o700), 0)
        let saved = state + "-saved"
        var first = ReviewedTrash(env: service.env)
        first.writeKey = { file, bytes, count in
            XCTAssertEqual(rename(state, saved), 0)
            XCTAssertEqual(symlink(saved, state), 0)
            return Darwin.write(file, bytes, count)
        }
        XCTAssertThrowsError(try first.review(scope: scope, path: source))
        XCTAssertThrowsError(try service.review(scope: scope, path: source))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: saved), [])
    }

    func testStrictScopeExclusionsAndFileTypes() throws {
        let excluded = scope + "/private", sibling = scope + "/private2/a copy"
        write(excluded + "/secret")
        write(sibling, "example")
        write("Downloads2/a")
        XCTAssertEqual(symlink(scope, home + "/alias"), 0)
        XCTAssertEqual(symlink(source, scope + "/link"), 0)
        XCTAssertEqual(mkfifo(scope + "/fifo", 0o600), 0)
        for path in ["a", scope, scope + "/private", scope + "/link", scope + "/fifo", source + "\0more", scope + "//a",
                     scope + "/./a", scope + "/private/../a", home + "/Downloads2/a", home + "/alias/a"] {
            XCTAssertThrowsError(try service.review(scope: scope, path: path), path)
        }
        XCTAssertThrowsError(try service.review(scope: home, path: home + "/alias/a"))
        for exclusion in [home, scope, excluded, home + "/alias", home + "/missing", "private", source] {
            XCTAssertThrowsError(try service.review(scope: scope, path: excluded + "/secret", exclusions: [exclusion]), exclusion)
        }
        if exists(scope + "/PRIVATE") {
            XCTAssertThrowsError(try service.review(scope: scope, path: excluded + "/secret", exclusions: [scope + "/PRIVATE"]))
        }
        XCTAssertEqual(link(source, scope + "/hard"), 0)
        XCTAssertThrowsError(try service.review(scope: scope, path: source))
        let selection = try service.review(scope: scope, path: sibling, exclusions: [excluded, excluded])
        XCTAssertEqual(service.consume(selection.token).result, "trashed")
        XCTAssertEqual(try read(source), "example")
        XCTAssertTrue(exists(excluded + "/secret"))
    }

    func testChangesWithTheSameSizeOrRestoredMtimeAndReplacementsAreRefused() throws {
        var info = stat()
        XCTAssertEqual(lstat(source, &info), 0)
        let first = try service.review(scope: scope, path: source)
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: source))
        try handle.write(contentsOf: Data("another".utf8))
        try handle.close()
        var times = [info.st_atimespec, info.st_mtimespec]
        XCTAssertEqual(utimensat(AT_FDCWD, source, &times, 0), 0)
        XCTAssertEqual(service.consume(first.token).reason, "changed")
        let second = try service.review(scope: scope, path: source)
        XCTAssertEqual(rename(source, source + ".saved"), 0)
        write(source, "another")
        XCTAssertEqual(service.consume(second.token).reason, "changed")
        let third = try service.review(scope: scope, path: source)
        XCTAssertEqual(rename(source, source + ".new"), 0)
        XCTAssertEqual(symlink(source + ".saved", source), 0)
        XCTAssertEqual(service.consume(third.token).result, "refused")
        XCTAssertEqual(try read(source), "another")
        XCTAssertFalse(exists(trash + "/a"))
    }

    func testAnAncestorOrExclusionReplacementInvalidatesTheSelection() throws {
        let excluded = scope + "/private"
        let first = try service.review(scope: scope, path: source, exclusions: [excluded])
        XCTAssertEqual(rename(excluded, excluded + "-old"), 0)
        folder("Downloads/private")
        XCTAssertEqual(service.consume(first.token).reason, "changed")
        write("Downloads/sub/a")
        let second = try service.review(scope: scope, path: scope + "/sub/a")
        XCTAssertEqual(rename(scope, scope + "-old"), 0)
        folder("Downloads")
        XCTAssertEqual(rename(scope + "-old/sub", scope + "/sub"), 0)
        XCTAssertEqual(service.consume(second.token).reason, "changed")
        XCTAssertTrue(exists(scope + "/sub/a"))
        XCTAssertFalse(exists(trash + "/a"))
    }

    func testMissingLinkedReplacedAndOccupiedTrash() throws {
        let selection = try service.review(scope: scope, path: source)
        XCTAssertEqual(rename(trash, trash + "-old"), 0)
        XCTAssertThrowsError(try service.review(scope: scope, path: source))
        XCTAssertEqual(service.consume(selection.token).reason, "trash_unavailable")
        XCTAssertFalse(exists(trash))
        XCTAssertEqual(symlink(trash + "-old", trash), 0)
        XCTAssertEqual(service.consume(selection.token).reason, "trash_unavailable")
        XCTAssertEqual(unlink(trash), 0)
        folder(".Trash")
        XCTAssertEqual(service.consume(selection.token).reason, "changed")
        write(".Trash/a", "other")
        XCTAssertThrowsError(try service.review(scope: home, path: trash + "/a"))
        XCTAssertEqual(symlink(trash + "/missing", trash + "/a 2"), 0)
        let second = try service.review(scope: scope, path: source)
        let outcome = service.consume(second.token)
        XCTAssertEqual(outcome.result, "trashed")
        XCTAssertEqual(outcome.destination, trash + "/a 3")
        XCTAssertEqual(try read(trash + "/a"), "other")
        XCTAssertTrue(Run.isSymlink(trash + "/a 2"))
        XCTAssertEqual(try read(trash + "/a 3"), "example")
        XCTAssertFalse(exists(source))
    }

    func testNumberingPreservesHiddenNamesAndExactExtensionBytes() throws {
        for (name, numbered) in [(".env", ".env 2"), ("trailing.", "trailing. 2"),
                                 ("\u{301}雪\t\n.tar.gz", "\u{301}雪\t\n.tar 2.gz"), ("é.pdf", "é 2.pdf")] {
            let path = scope + "/" + name
            writeExactName(path)
            writeExactName(trash + "/" + name)
            let selection = try service.review(scope: scope, path: path)
            let outcome = service.consume(selection.token)
            let destination = try XCTUnwrap(outcome.destination)
            XCTAssertTrue(destination.utf8.elementsEqual((trash + "/" + numbered).utf8))
            XCTAssertTrue(outcome.path.utf8.elementsEqual(path.utf8))
            XCTAssertEqual(renameatx_np(AT_FDCWD, destination, AT_FDCWD, path, UInt32(RENAME_EXCL)), 0)
            var info = stat()
            XCTAssertEqual(lstat(path, &info), 0)
            XCTAssertEqual(ReviewedTrash.Identity(info), selection.identity)
        }
    }

    func testNumberingNeverTruncatesAnOverlongNameOrStagesTheSource() throws {
        let name = String(repeating: "a", count: Int(NAME_MAX))
        let path = scope + "/" + name
        write(path, "original")
        write(trash + "/" + name, "other")
        let selection = try service.review(scope: scope, path: path)
        let outcome = service.consume(selection.token)
        XCTAssertEqual(outcome.result, "refused")
        XCTAssertEqual(outcome.reason, "trash_unavailable")
        XCTAssertNil(outcome.destination)
        XCTAssertEqual(try read(trash + "/" + name), "other")
        XCTAssertEqual(try read(path), "original")
        XCTAssertEqual(unlink(trash + "/" + name), 0)
        XCTAssertEqual(service.consume(selection.token).result, "trashed")
    }

    private func consumeRacing(before step: Int, change: @escaping (Int32) -> Void) throws -> ReviewedTrash.Outcome {
        let selection = try service.review(scope: scope, path: source)
        var moving = service!
        let native = moving.rename
        var calls = 0
        moving.rename = { from, name, to, targetName in
            calls += 1
            if calls == step { change(from) }
            return native(from, name, to, targetName)
        }
        let outcome = moving.consume(selection.token)
        XCTAssertGreaterThanOrEqual(calls, step)
        return outcome
    }

    func testLastInstantLeafReplacementsNeverEnterTrash() throws {
        for useLink in [false, true] {
            write(source, "example")
            let saved = source + (useLink ? "-link" : "-regular")
            let outcome = try consumeRacing(before: 1) { [self] _ in
                XCTAssertEqual(rename(source, saved), 0)
                if useLink {
                    XCTAssertEqual(symlink(saved, source), 0)
                } else {
                    write(source, "foreign")
                }
            }
            XCTAssertEqual(outcome.result, "failed")
            XCTAssertEqual(outcome.reason, "recovery_required")
            XCTAssertEqual(outcome.destination, saved)
            XCTAssertEqual(try read(saved), "example")
            XCTAssertFalse(exists(source))
            let folders = try FileManager.default.contentsOfDirectory(atPath: scope)
            let replacements = folders.filter { $0.hasPrefix("macup-recovery-") }.map { scope + "/" + $0 + "/a" }
            let replacement = try XCTUnwrap(replacements.first { Run.isSymlink($0) == useLink })
            XCTAssertEqual(try read(replacement), useLink ? "example" : "foreign")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash), [])
        }
    }

    func testPinnedParentAndTrashResistReplacementDuringRename() throws {
        let oldScope = scope + "-old", oldTrash = trash + "-old"
        let first = try consumeRacing(before: 1) { [self] _ in
            XCTAssertEqual(rename(scope, oldScope), 0)
            folder("Downloads")
            write(source, "replacement")
        }
        XCTAssertEqual(first.reason, "changed")
        XCTAssertEqual(try read(oldScope + "/a"), "example")
        XCTAssertEqual(try read(source), "replacement")
        let second = try consumeRacing(before: 2) { [self] _ in
            XCTAssertEqual(rename(trash, oldTrash), 0)
            XCTAssertEqual(symlink(oldTrash, trash), 0)
        }
        XCTAssertEqual(second.reason, "changed")
        XCTAssertEqual(try read(source), "replacement")
        XCTAssertFalse(exists(oldTrash + "/a"))
    }

    func testLastInstantWriteWithRestoredMtimeIsRolledBack() throws {
        var info = stat()
        XCTAssertEqual(lstat(source, &info), 0)
        let outcome = try consumeRacing(before: 2) { directory in
            let file = openat(directory, "a", O_WRONLY)
            XCTAssertGreaterThanOrEqual(file, 0)
            defer { close(file) }
            XCTAssertEqual(Darwin.write(file, "changed", 7), 7)
            var times = [info.st_atimespec, info.st_mtimespec]
            XCTAssertEqual(futimens(file, &times), 0)
        }
        XCTAssertEqual(outcome.reason, "changed")
        XCTAssertEqual(try read(source), "changed")
        XCTAssertFalse(exists(trash + "/a"))
    }

    func testLastInstantCollisionAndCrossVolumeFailureRestoreTheSource() throws {
        let collision = try consumeRacing(before: 2) { [self] _ in write(".Trash/a", "other") }
        XCTAssertEqual(collision.reason, "collision")
        XCTAssertEqual(try read(trash + "/a"), "other")
        XCTAssertEqual(try read(source), "example")
        let numbered = try consumeRacing(before: 2) { [self] _ in write(".Trash/a 2", "late") }
        XCTAssertEqual(numbered.reason, "collision")
        XCTAssertEqual(try read(trash + "/a 2"), "late")
        XCTAssertFalse(exists(trash + "/a 3"))
        XCTAssertEqual(try read(source), "example")
        XCTAssertEqual(rename(trash + "/a", trash + "/b"), 0)
        let selection = try service.review(scope: scope, path: source)
        let native = service.rename
        var calls = 0
        service.rename = { from, name, to, targetName in
            calls += 1
            if calls == 2 { errno = EXDEV; return -1 }
            return native(from, name, to, targetName)
        }
        let outcome = service.consume(selection.token)
        XCTAssertEqual(outcome.result, "failed")
        XCTAssertEqual(outcome.reason, "move_failed")
        XCTAssertEqual(try read(source), "example")
        XCTAssertFalse(exists(trash + "/a"))
    }

    func testRecoveryNeverOverwritesAConcurrentNewItem() throws {
        let outcome = try consumeRacing(before: 2) { [self] _ in
            write(source, "new")
            write(".Trash/a", "occupied")
        }
        XCTAssertEqual(outcome.result, "failed")
        XCTAssertEqual(outcome.reason, "recovery_required")
        XCTAssertEqual(try read(source), "new")
        XCTAssertEqual(try read(trash + "/a"), "occupied")
        let recovery = try XCTUnwrap(outcome.destination)
        XCTAssertTrue(recovery.hasPrefix(scope + "/macup-recovery-"))
        XCTAssertEqual(try read(recovery), "example")
    }

    func testAppRemovalRequiresFreshPositiveOwnershipEvidenceForEachItem() throws {
        let app = scope + "/Example.app", data = scope + "/Related"
        write("Downloads/Example.app/Contents/Info.plist")
        write("Downloads/Related/file")
        let allow: ReviewedTrash.AppValidator = { [self] item in
            XCTAssertEqual(item.scope, scope)
            XCTAssertEqual(item.app, app)
            XCTAssertTrue([app, data].contains(item.originalPath))
            XCTAssertTrue(exists(item.currentPath))
            return "owner-1"
        }
        XCTAssertThrowsError(try service.review(scope: scope, path: app))
        XCTAssertThrowsError(try service.reviewApp(scope: scope, path: app, app: app) { _ in "" })
        let bundle = try service.reviewApp(scope: scope, path: app, app: app, validate: allow)
        let related = try service.reviewApp(scope: scope, path: data, app: app, validate: allow)
        for selection in [bundle, related] {
            XCTAssertEqual(service.consume(selection.token).reason, "app_refused")
            XCTAssertEqual(service.consume(selection.token) { _ in "owner-2" }.reason, "app_refused")
            XCTAssertEqual(service.consume(selection.token) { _ in throw ReviewedTrash.Failure.appRefused }.reason, "app_refused")
            XCTAssertTrue(exists(selection.path))
        }
        XCTAssertEqual(service.consume(related.token, validateApp: allow).result, "trashed")
        XCTAssertTrue(exists(app))
        XCTAssertEqual(service.consume(bundle.token, validateApp: allow).result, "trashed")
        XCTAssertTrue(exists(trash + "/Related/file"))
        XCTAssertTrue(exists(trash + "/Example.app/Contents/Info.plist"))
    }

    func testNestedAppChangesDuringEitherRenameAreRolledBack() throws {
        let validator: ReviewedTrash.AppValidator = { [self] item in try read(item.currentPath + "/Contents/file") }
        for step in [1, 2] {
            let app = scope + "/Example\(step).app"
            write(app + "/Contents/file", "reviewed")
            let selection = try service.reviewApp(scope: scope, path: app, app: app, validate: validator)
            var moving = service!
            let native = moving.rename
            var calls = 0
            moving.rename = { from, name, to, targetName in
                calls += 1
                if calls == step {
                    let file = openat(from, name + "/Contents/file", O_WRONLY)
                    XCTAssertGreaterThanOrEqual(file, 0)
                    XCTAssertEqual(Darwin.write(file, "modified", 8), 8)
                    XCTAssertEqual(close(file), 0)
                }
                return native(from, name, to, targetName)
            }
            let outcome = moving.consume(selection.token, validateApp: validator)
            XCTAssertEqual(outcome.result, "refused")
            XCTAssertEqual(outcome.reason, "app_refused")
            XCTAssertEqual(calls, step + 1)
            XCTAssertEqual(try read(app + "/Contents/file"), "modified")
            XCTAssertFalse(exists(trash + "/Example\(step).app"))
        }
    }

    func testRelatedItemNeedsPositiveEvidenceInStagingAndTrash() throws {
        let app = scope + "/Example.app", data = scope + "/Related"
        write(app + "/Contents/Info.plist")
        write(data + "/file", "reviewed")
        for refuseInTrash in [false, true] {
            let validator: ReviewedTrash.AppValidator = { [self] item in
                XCTAssertEqual(item.scope, scope)
                XCTAssertEqual(item.app, app)
                XCTAssertEqual(item.originalPath, data)
                if item.currentPath == trash + "/Related" {
                    XCTAssertTrue(refuseInTrash)
                    throw ReviewedTrash.Failure.unavailable
                }
                if item.currentPath != data && !refuseInTrash { return "" }
                return try read(item.currentPath + "/file")
            }
            let selection = try service.reviewApp(scope: scope, path: data, app: app, validate: validator)
            let outcome = service.consume(selection.token, validateApp: validator)
            XCTAssertEqual(outcome.reason, "app_refused")
            XCTAssertEqual(try read(data + "/file"), "reviewed")
            XCTAssertFalse(exists(trash + "/Related"))
        }
    }

    func testStageAndTrashReplacementsAreNotRestoredOverTheSource() throws {
        for step in [1, 2] {
            write(source, "example")
            if step == 2 { write(".Trash/a", "occupied") }
            let selection = try service.review(scope: scope, path: source)
            var moving = service!
            let native = moving.rename
            var calls = 0
            moving.rename = { from, name, to, targetName in
                calls += 1
                let result = native(from, name, to, targetName)
                if calls == step {
                    XCTAssertEqual(renameat(to, targetName, to, "saved"), 0)
                    let file = openat(to, targetName, O_CREAT | O_EXCL | O_WRONLY, 0o600)
                    XCTAssertGreaterThanOrEqual(file, 0)
                    XCTAssertEqual(Darwin.write(file, "other", 5), 5)
                    XCTAssertEqual(close(file), 0)
                }
                return result
            }
            let outcome = moving.consume(selection.token)
            XCTAssertEqual(outcome.result, "failed")
            XCTAssertEqual(outcome.reason, "recovery_required")
            XCTAssertFalse(exists(source))
            let directory = Measure.parent(try XCTUnwrap(outcome.destination))
            if step == 1 {
                XCTAssertTrue(directory.hasPrefix(scope + "/macup-recovery-"))
            } else {
                XCTAssertEqual(directory, trash)
                XCTAssertEqual(try read(trash + "/a"), "occupied")
            }
            XCTAssertEqual(outcome.destination, directory + "/saved")
            XCTAssertEqual(try read(directory + "/saved"), "example")
            XCTAssertEqual(try read(directory + (step == 1 ? "/a" : "/a 2")), "other")
        }
    }

    func testTrashNeedsWriteAndSearchButNotListing() throws {
        XCTAssertEqual(chmod(trash, 0o500), 0)
        defer { chmod(trash, 0o700) }
        XCTAssertThrowsError(try service.review(scope: scope, path: source))
        XCTAssertEqual(chmod(trash, 0o300), 0)
        let selection = try service.review(scope: scope, path: source)
        XCTAssertEqual(service.consume(selection.token).result, "trashed")
        XCTAssertEqual(try read(trash + "/a"), "example")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: scope), ["private"])
    }

    func testPersonalMoveRollsBackWhenAnAncestorBecomesAPackageDuringEitherRename() throws {
        var finder = [UInt8](repeating: 0, count: 32)
        finder[8] = 0x20
        for step in [1, 2] {
            let outcome = try consumeRacing(before: step) { [self] _ in
                XCTAssertEqual(setxattr(scope, "com.apple.FinderInfo", finder, finder.count, 0, 0), 0)
            }
            XCTAssertEqual(outcome.reason, "changed")
            XCTAssertEqual(try read(source), "example")
            XCTAssertFalse(exists(trash + "/a"))
            XCTAssertEqual(removexattr(scope, "com.apple.FinderInfo", 0), 0)
        }
    }

    func testReplacingAnExclusionDuringTheFinalRenameRollsBack() throws {
        let excluded = scope + "/private"
        let selection = try service.review(scope: scope, path: source, exclusions: [excluded])
        let native = service.rename
        var calls = 0
        service.rename = { [unowned self] from, name, to, targetName in
            calls += 1
            if calls == 2 {
                XCTAssertEqual(rename(excluded, excluded + "-saved"), 0)
                folder("Downloads/private")
            }
            return native(from, name, to, targetName)
        }
        XCTAssertEqual(service.consume(selection.token).reason, "changed")
        XCTAssertEqual(try read(source), "example")
        XCTAssertFalse(exists(trash + "/a"))
    }

    func testAppValidationCannotRedirectAPreviouslyCheckedFolder() throws {
        let app = scope + "/Example.app"
        write("Downloads/Example.app/Contents/Info.plist", "original")
        let selection = try service.reviewApp(scope: scope, path: app, app: app) { _ in "example" }
        let outcome = service.consume(selection.token) { [self] _ in
            XCTAssertEqual(rename(app, app + "-saved"), 0)
            write("Downloads/Example.app/Contents/Info.plist", "new")
            return "example"
        }
        XCTAssertEqual(outcome.result, "refused")
        XCTAssertEqual(try read(app + "/Contents/Info.plist"), "new")
        XCTAssertEqual(try read(app + "-saved/Contents/Info.plist"), "original")
        XCTAssertFalse(exists(trash + "/Example.app"))
    }
}
