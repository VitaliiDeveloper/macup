@testable import MacupCore
import XCTest

/// Every task in `Tasks.all` has exactly one row in the docs: docs/checks.md, docs/updates.md, docs/what-it-cleans.md.
final class DocsTablesTests: XCTestCase {
    func testEveryTaskHasOneRow() {
        var rows: [String] = []
        for (group, file) in [("check", "docs/checks.md"), ("update", "docs/updates.md"), ("clean", "docs/what-it-cleans.md")] {
            let text = Checkout.read(file)
            XCTAssertFalse(text.isEmpty, "no \(file)")
            rows += text.split(separator: "\n").compactMap { line in
                line.hasPrefix("| `\(group).") ? String(line.dropFirst(3).prefix { $0 != "`" }) : nil
            }
        }
        let ids = Tasks.all.map(\.id)
        XCTAssertEqual(Set(ids).subtracting(rows).sorted(), [], "tasks with no row in the docs")
        XCTAssertEqual(Set(rows).subtracting(ids).sorted(), [], "rows in the docs of no task")
        XCTAssertEqual(Dictionary(grouping: rows, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted(), [], "tasks with two rows")
    }
}
