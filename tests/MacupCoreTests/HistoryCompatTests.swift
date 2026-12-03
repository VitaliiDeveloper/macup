import Foundation
@testable import MacupCore
import XCTest

/// history.csv is shared: the app's own macup and an older one from Homebrew write and read the same file. Here are the
/// readers of v3.4.0 (`git show v3.4.0:Sources/MacupCore/Commands/History.swift`, and the split of `Summary.trends`),
/// copied as they are: they stand for a macup that cannot be changed any more, so they must never follow this code.
final class HistoryCompatTests: XCTestCase {
    private enum V340 {
        static func fields(_ record: String) -> [String] {
            var parts = record.isEmpty ? [] : record.unicodeScalars.split(separator: ",", omittingEmptySubsequences: false).map { String(String.UnicodeScalarView($0)) }
            while parts.count < 11 { parts.append("") }
            return parts
        }

        static func json(_ records: [String]) -> String {
            func number(_ value: String) -> String { value.isEmpty ? "null" : awkString(Awk.number(value) + 0) }
            let runs = records.map(fields).map { field in
                "{\"date\":\"\(field[0])\",\"mode\":\"\(field[1])\",\"free_kb\":\(number(field[2])),\"total_kb\":\(number(field[3]))," +
                    "\"memory_free_pct\":\(number(field[4])),\"swap_mb\":\(number(field[5])),\"battery_cycles\":\(number(field[6]))," +
                    "\"battery_max_pct\":\(number(field[7])),\"updated\":\(number(field[8])),\"freed_kb\":\(number(field[9])),\"warnings\":\(number(field[10]))}"
            }
            return "{\"schema\":1,\"runs\":[" + runs.joined(separator: ",") + "]}\n"
        }

        static func awkString(_ value: Double) -> String {
            var whole = 0.0
            return Awk.format(modf(value, &whole) == 0 ? "%.30g" : "%.6g", value)
        }

        /// What `trends` takes from the previous run: date, free, swap, battery cycles and capacity.
        static func trends(_ previous: String) -> [String] {
            let fields = previous.split(separator: ",", maxSplits: 10, omittingEmptySubsequences: false).map(String.init)
            func field(_ index: Int) -> String { index < fields.count ? fields[index] : "" }
            return [field(0), field(2), field(5), field(6), field(7)]
        }
    }

    private let old = "2026-12-01 10:00,check,1000,2000,40,512,100,90,2,4096,1"

    func testTheOlderMacupReadsTheNewColumnsAsIfTheyWereNotThere() {
        for added in [",2048,app,/Users/me/Library/Logs/macup/macup_2026-12-03_14-02.md", ",0,terminal,/Users/a, b/Library/Logs/macup/x.md", ",,,"] {
            let new = old + added
            XCTAssertEqual(V340.json([old, new]), V340.json([old, old]), added)
            XCTAssertEqual(Array(V340.fields(new).prefix(11)), V340.fields(old), added)
            XCTAssertEqual(V340.trends(new), V340.trends(old), added)
        }
    }

    func testTheNewReaderReadsWhatTheOlderMacupWrote() throws {
        let home = NSTemporaryDirectory() + "macup-history-compat-\(getpid())"
        defer { try? FileManager.default.removeItem(atPath: home) }
        let env = try Env(["HOME": home])
        try FileManager.default.createDirectory(atPath: (env.history as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try (old + "\n" + old + ",2048,app,/r, 1.md\n" + old + "\n").write(toFile: env.history, atomically: true, encoding: .utf8)
        let text = History.json(OneOff.Context(try Arguments.parse(["history", "--json"]), env: env, translations: "{}"))
        let runs = try XCTUnwrap((try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])?["runs"] as? [[String: Any]])
        XCTAssertEqual(runs.count, 3)
        for run in runs { XCTAssertEqual(run["free_kb"] as? Int, 1000); XCTAssertEqual(run["warnings"] as? Int, 1) }
        XCTAssertEqual(runs.map { $0["by"] as? String }, ["", "app", ""])
        XCTAssertEqual(runs.map { $0["report"] as? String }, ["", "/r, 1.md", ""])
        XCTAssertTrue(runs[0]["trashed_kb"] is NSNull)
        XCTAssertEqual(runs[1]["trashed_kb"] as? Int, 2048)
    }
}
