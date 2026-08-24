import XCTest
import SwiftUI
@testable import Anees

/// Bidirectional text handling.
///
/// Layout mirroring itself is verified visually and in `AneesUITests`; these
/// cover the string-level bidi problems that silently corrupt mixed content.
final class RightToLeftTests: XCTestCase {

    // MARK: - Isolation

    /// "3 / 10" beside Arabic reorders to "10 / 3" without isolation, because the
    /// digits and the slash are bidi-neutral and absorb the surrounding direction.
    func testIsolationWrapsInFirstStrongIsolate() {
        let isolated = "3 / 10".bidiIsolated
        XCTAssertTrue(isolated.hasPrefix("\u{2068}"), "missing FSI")
        XCTAssertTrue(isolated.hasSuffix("\u{2069}"), "missing PDI")
        XCTAssertTrue(isolated.contains("3 / 10"), "content altered")
    }

    func testForcedLTRWrapsInLeftToRightIsolate() {
        let email = "sara@anees.app".forcedLTR
        XCTAssertTrue(email.hasPrefix("\u{2066}"), "missing LRI")
        XCTAssertTrue(email.hasSuffix("\u{2069}"), "missing PDI")
    }

    func testIsolationIsReversible() {
        let original = "السؤال 3 / 10"
        let stripped = original.bidiIsolated
            .replacingOccurrences(of: "\u{2068}", with: "")
            .replacingOccurrences(of: "\u{2069}", with: "")
        XCTAssertEqual(stripped, original)
    }

    // MARK: - Directional icons

    /// `AppIcons.back` must stay a semantic symbol. `chevron.left`/`chevron.right`
    /// already auto-mirror under RTL, so naming one of those here double-flips and
    /// points the wrong way — a bug that only appears in the Arabic build.
    func testDirectionalIconsUseSemanticSymbols() {
        XCTAssertEqual(AppIcons.back, "chevron.backward")
        XCTAssertEqual(AppIcons.next, "chevron.forward")
        XCTAssertEqual(AppIcons.backArrow, "arrow.backward")
        XCTAssertEqual(AppIcons.nextArrow, "arrow.forward")
    }

    func testNoDirectionalIconNamesLeftOrRight() {
        let directional = [
            AppIcons.back, AppIcons.next,
            AppIcons.backArrow, AppIcons.nextArrow
        ]
        for symbol in directional {
            XCTAssertFalse(
                symbol.contains(".left") || symbol.contains(".right"),
                "\(symbol) is visually absolute; use the .backward/.forward variant"
            )
        }
    }
}
