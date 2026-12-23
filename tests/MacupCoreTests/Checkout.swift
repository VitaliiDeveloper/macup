import Foundation
import XCTest
@testable import MacupCore

/// Files of this checkout a test reads: the translations, the bootstrap, and expected values kept in Fixtures/.
enum Checkout {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path

    static func read(_ relative: String) -> String {
        (try? String(contentsOfFile: "\(root)/\(relative)", encoding: .utf8)) ?? ""
    }

    /// tests/MacupCoreTests/Fixtures/`name`.
    static func fixture(_ name: String) -> String {
        let text = read("tests/MacupCoreTests/Fixtures/\(name)")
        if text.isEmpty { XCTFail("no fixture tests/MacupCoreTests/Fixtures/\(name)") }
        return text
    }
}

extension XCTestCase {
    func makeTestOutput(to path: String = "/dev/null") -> Output {
        let descriptor = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        addTeardownBlock { if descriptor >= 0 { close(descriptor) } }
        return Output(i18n: I18n(lang: .en, translations: [:]), colors: .off, fd: descriptor)
    }
}
