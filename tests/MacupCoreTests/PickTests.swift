@testable import MacupCore
import XCTest

/// cleanup.sh `pick`: which candidates an answer at the end of a check takes.
final class PickTests: XCTestCase {
    func testChooseIsBashPick() throws {
        // task, level, picked by a clean, KB, kind
        let rows: [(String, Int, Bool, Int64, Candidate.Kind)] = [
            ("clean.a", 1, true, 2048, .empty), ("clean.profiles", 1, true, 1, .rm), ("clean.b", 2, true, 10, .empty), ("clean.e", 2, true, 1024, .trash),
            ("clean.c", 3, true, 5000, .rm), ("clean.d", 2, false, 3000, .rm), ("clean.orphan_agents", 3, false, 0, .cmd), ("clean.dev_containers", 3, false, 0, .cmd),
            ("clean.orphan_data", 3, false, 4096, .cmd),
        ]
        let list = rows.map { Candidate(task: $0.0, level: $0.1, auto: $0.2, label: $0.0, kb: $0.3, kind: $0.4, paths: "", proc: "", measureDir: "", open: "", info: "", key: "") }
        // the indexes 2.9's bash pick gives for each answer; the rows are already in the order a check shows them
        let answers: [(String, [Int])] = [
            ("", []), ("1", [0]), ("1,3", [0, 3]), ("1-9999", [0, 1, 3, 4, 5]), ("08", [8]), ("0", []), ("5-2", []), ("safe", [0, 1]),
            ("standard", [0, 1, 2, 3]), ("aggressive", [0, 1, 2, 3, 4]), ("6-6", [6]), ("06-6", []), ("3", [3]), ("3-3", [3]), ("zzz, 999", []),
            (" 1 , 4 ", [0, 4]), ("1-2-3", []), ("-n", []), ("12345", []), ("4-", []), ("1\t3", [0, 3]), ("7", [7]), ("4-6", [4, 5]),
            ("safe,7", [0, 1, 7]), ("Safe", []), ("0001-0003", [0, 1, 3]), ("10000", []), ("5-9", [5]),
        ]
        let i18n = I18n(lang: .en, translations: [:])
        XCTAssertEqual(Pick.choose("4-8", list, i18n), [4, 5], "4-8: the visible 4th to 8th, without the leftover and the dev container, which only their own number takes")
        for (answer, picked) in answers {
            XCTAssertEqual(Pick.choose(answer, list, i18n), picked, answer.debugDescription)
        }
    }

    func testRangesNeverTakeChats() {
        let list = ["clean.a", "clean.b", "clean.ai_chats_gone", "clean.ai_chats_old", "clean.editor_workspaces"].map {
            Candidate(task: $0, level: 3, auto: false, label: $0, kb: 2048, kind: .trash, paths: "", proc: "", measureDir: "", open: "", info: "", key: "")
        }
        let i18n = I18n(lang: .en, translations: [:])
        XCTAssertEqual(Pick.choose("1-5", list, i18n), [0, 1], "an editor's workspace data holds its AI chats")
        XCTAssertEqual(Pick.choose("3,4-4,5-5", list, i18n), [2], "range-shaped, even of one")
        XCTAssertEqual(Pick.choose("5", list, i18n), [4])
    }
}
