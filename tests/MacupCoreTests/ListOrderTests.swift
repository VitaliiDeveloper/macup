@testable import MacupCore
import XCTest

/// A check lists caches safe, standard, aggressive, then those only a pick takes, then data rows; a typed number takes the
/// row printed with it.
final class ListOrderTests: AIChatsTestCase {
    private func row(_ task: String, _ level: Int, auto: Bool = true, kb: Int64 = 2048, kind: Candidate.Kind = .empty, _ label: String) -> Candidate {
        Candidate(task: task, level: level, auto: auto, label: label, kb: kb, kind: kind, paths: "", proc: "", measureDir: "", open: "", info: "", key: label)
    }

    private var registered: [Candidate] {
        [row("clean.a", 1, "safe A"), row("clean.ai_chats_gone", 3, auto: false, kind: .trash, "chats"), row("clean.b", 2, "standard B"),
         row("clean.trash", 3, auto: false, kind: .trash, "Trash"), row("clean.c", 3, "aggressive C"), row("clean.dev_containers", 3, auto: false, kind: .cmd, "container"),
         row("clean.d", 2, "standard D"), row("clean.e", 1, "safe E"), row("clean.f", 1, kb: 10, "hidden safe F"), row(Cleaners.worktreeTask, 3, auto: false, kind: .cmd, "worktree"),
         row("clean.g", 3, "aggressive G"), row(Strays.task, 3, auto: false, kind: .cmd, "stray")]
    }

    func testOrder() {
        let list = registered
        XCTAssertEqual(Candidates.shown(list).map { list[$0].label },
                       ["safe A", "safe E", "hidden safe F", "standard B", "standard D", "aggressive C", "aggressive G", "Trash", "chats", "container", "worktree", "stray"])
    }

    func testPrintedNumberPicksThatRow() throws {
        let run = try makeRun()
        run.candidates.list = registered
        Cleanup.list(run)
        // "   3  standard      2.0 MB  standard B"; a program left running has no size
        let pattern = try NSRegularExpression(pattern: "^ +([0-9]+)  (safe|standard|aggressive) +(?:[0-9.]+ [KMG]?B)?  ([^(]+?)(?: \\(.*)?$")
        let rows = printed(run).split(separator: "\n").compactMap { line -> (Int, String)? in
            let line = String(line), range = NSRange(line.startIndex..., in: line)
            guard let match = pattern.firstMatch(in: line, range: range), let number = Range(match.range(at: 1), in: line),
                  let label = Range(match.range(at: 3), in: line) else { return nil }
            return (Int(line[number])!, String(line[label]))
        }
        XCTAssertEqual(rows.map(\.1), ["safe A", "safe E", "standard B", "standard D", "aggressive C", "aggressive G", "Trash", "chats", "container", "worktree", "stray"])
        let i18n = I18n(lang: .en, translations: [:]), list = run.candidates.list
        for (number, label) in rows {
            XCTAssertEqual(Pick.choose(String(number), list, i18n).map { list[$0].label }, [label], "number \(number)")
        }
        // a clean runs in the order the cleaners gave: the Trash is emptied before what later rows move there
        XCTAssertEqual(Pick.choose("1-4", list, i18n).map { list[$0].label }, ["safe A", "standard B", "standard D", "safe E"])
        XCTAssertEqual(Pick.choose("safe", list, i18n).map { list[$0].label }, ["safe A", "safe E", "hidden safe F"])
        let cleanable = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(Cleanup.json(run).utf8)) as? [[String: Any]])
        XCTAssertEqual(cleanable.compactMap { $0["text"] as? String }, Candidates.shown(list).map { list[$0].label }, "--json cleanable in the order shown")
    }
}
