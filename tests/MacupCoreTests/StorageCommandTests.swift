@testable import MacupCore
import XCTest

final class StorageCommandTests: XCTestCase {
    func testStandaloneSyntaxKeepsPathsAndOrderWithoutLegacyActions() throws {
        let path = "/home/a\tb\né "
        let cases: [([String], StorageCommand)] = [
            (["scan", "/home", "--changes"], .scan("/home", changes: true)),
            (["duplicates", "/home"], .duplicates("/home")),
            (["apps"], .apps),
            (["review", "/home", "--file", path, "--file", "/home/two"], .review("/home", files: [path, "/home/two"])),
            (["review-app", "/One.app", "--related", path], .reviewApp("/One.app", related: [path])),
            (["trash", "first", "--token", "second"], .trash(["first", "second"])),
        ]
        for (words, expected) in cases {
            let arguments = try Arguments.parse(["--json", "storage"] + words + ["--lang=ua", "--no-color"])
            XCTAssertEqual(arguments.storage, expected)
            XCTAssertTrue(arguments.json && arguments.noColor)
            XCTAssertEqual(arguments.lang, .uk)
            XCTAssertNil(arguments.command)
            XCTAssertNil(arguments.action)
            XCTAssertFalse(arguments.apps || arguments.events || arguments.yes || arguments.deep)
            XCTAssertTrue(arguments.pick.isEmpty)
        }
        let folders = ["--exclude-dir", path, "--exclude-dir", path]
        for words in [["storage", "scan", "/home"], ["storage", "duplicates", "/home"], ["storage", "review", "/home", "--file", path],
                      ["check", "--deep"], ["-n", "deep"], ["--deep"], ["deep"]] {
            XCTAssertEqual(try Arguments.parse(words + folders).excludedDirectories, [path, path])
        }
        XCTAssertEqual(try Arguments.parse(["uninstall", "--yes"]).command, .uninstall)
        XCTAssertTrue(try Arguments.parse(["apps"]).apps)
    }

    func testStorageAsLegacyPickMatchesJoinedForm() throws {
        for prefix in [[], ["clean"], ["check"], ["--no-update"], ["--pick", "missing"]] {
            let arguments = try Arguments.parse(prefix + ["--pick", "storage"])
            XCTAssertEqual(arguments, try Arguments.parse(prefix + ["--pick=storage"]))
            XCTAssertEqual(arguments.action, "clean")
            XCTAssertNil(arguments.storage)
        }
    }

    func testConsumedStorageKeepsLegacyReadOnlyCommands() throws {
        for command in ["apps", "docs", "help", "--help", "-h", "version", "--version", "-v",
                        "last", "--last", "history", "--history", "tasks", "--tasks", "reports", "--reports"] {
            let joined = try Arguments.parse([command, "--only=storage"])
            XCTAssertEqual(try Arguments.parse([command, "--only", "storage"]), joined, command)
            if command != "apps" {
                XCTAssertEqual(try Arguments.parse(["--only", "storage", command]), joined, command)
            }
        }
    }

    func testWholeStorageRequestIsRejectedBeforeLegacyOrDestructiveDispatch() {
        let invalid = [
            "storage", "storage garbage", "storage apps --events", "storage scan relative", "storage scan /one/../two",
            "storage scan /one /two", "storage scan /one --exclude-dir", "storage scan /one --changes --changes",
            "storage duplicates /one --changes", "storage apps --exclude-dir /one", "storage apps --lang invalid",
            "storage review /one", "storage review /one --file relative", "storage review /one --related /two",
            "storage review-app /One.app --related /two --related /two", "storage review-app /One.app --file /two",
            "storage trash", "storage trash --token second", "storage trash first second", "storage trash first --token",
            "storage trash first --token first", "storage trash first --token clean", "storage trash first --token docs", "storage trash first --token --yes",
            "storage trash first --pick key", "storage trash first --yes", "storage trash first --events",
            "storage trash first --exclude-dir /one", "storage trash first uninstall", "storage scan /one clean",
            "storage apps update", "clean --pick storage apps", "uninstall --yes storage apps", "reports storage apps",
            "clean --pick storage trash first", "uninstall --yes --only storage", "self-update --skip storage",
            "apps --only storage --json apps", "help --only storage apps", "apps --only storage storage apps",
            "version --pick storage uninstall --yes", "apps --only storage upgrade", "help --only storage selfupdate",
            "reports clean --yes --only storage", "--skip storage schedule weekly", "--pick storage --config",
            "--skip storage --reports clean --yes", "reports open --only storage", "--reports clean --only storage --reports",
            "--pick storage --json scan /one", "check --pick storage review /one --file /one/file",
            "clean --only storage apps", "--only storage --json apps", "--skip --only storage apps", "check --lang storage apps",
            "--deep storage scan /one", "--only storage apps", "clean --token first", "uninstall --yes --file /one",
            "check --exclude-dir /one", "deep --exclude-dir relative", "deep --exclude-dir /one --pick key",
            "clean --deep --exclude-dir /one", "apps --deep --exclude-dir /one", "--deep --only --exclude-dir",
        ]
        for line in invalid {
            XCTAssertThrowsError(try Arguments.parse(line.split(separator: " ").map(String.init)), line) { error in
                switch error as? Arguments.Failure {
                case .badStorage, .badExclusion: break
                default: XCTFail("Unexpected error for \(line)")
                }
            }
        }
        XCTAssertThrowsError(try Arguments.parse(["storage", "trash", ""]))
    }

    func testTextShowsPartialTotalsDeltasAndEscapedPaths() {
        let item = StorageItem(path: "/one/a\nb\t ", logicalBytes: 9, allocatedBytes: 4096, modified: 1_700_000_000)
        var group = StorageGroup(group: "children", scope: "/one", incomplete: true, truncated: true,
                                 logicalBytes: 99, allocatedBytes: 8192, items: [item], baselineMissing: true)
        let i18n = I18n(lang: .uk, translations: ["Immediate contents": ["uk": "CONTENTS"]])
        func rendered() -> String {
            StorageReport(scope: "/one", groups: [group], matchedLogicalBytes: 9, matchedAllocatedBytes: 4096,
                          privateStateExcluded: true).text(i18n)
        }
        let text = rendered()
        for fragment in ["CONTENTS  99 B logical, 8.0 KiB allocated", "\"/one/a\\nb\\t \"  9 B logical, 4.0 KiB allocated",
                         "modified 2023", "incomplete", "Totals include all matches", "No previous measurement", "private macup",
                         "Unique filter matches: 9 B logical, 4.0 KiB allocated"] {
            XCTAssertTrue(text.contains(fragment), fragment)
        }
        group.baselineMissing = false
        let changes: [(Int64, String)] = [
            (0, "0 B"), (1, "+1 B"), (-1, "-1 B"), (1023, "+1023 B"), (-1024, "-1.0 KiB"),
            (4096, "+4.0 KiB"), (-1_572_864, "-1.5 MiB"), (5 << 30, "+5.0 GiB"),
            (.min, "-8.0 EiB"), (.max, "+8.0 EiB"),
        ]
        for (change, expected) in changes {
            group.deltaBytes = change
            XCTAssertTrue(rendered().contains("Change in allocated space: \(expected)"), expected)
            XCTAssertTrue(group.json.contains("\"delta_bytes\":\(change)"))
        }
        let outcome = ReviewedTrash.Outcome(path: item.path, result: "failed", destination: "/saved", reason: "recovery_required")
        for fragment in ["Failed", "\"/one/a\\nb\\t \"", "\"/saved\"", "recovery_required", "macup-recovery"] {
            XCTAssertTrue(outcome.text(i18n).contains(fragment))
        }
    }
}
