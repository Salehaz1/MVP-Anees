import XCTest
import SwiftUI
@testable import Anees

/// `LearningModule` binds each activity's title, subtitle, icon, and colours as
/// one type so they cannot drift apart across the home grid, the parent
/// dashboard, and the progress screens. These assert that binding holds.
final class LearningModuleTests: XCTestCase {

    func testEveryModuleHasArabicCopy() {
        for module in LearningModule.allCases {
            XCTAssertFalse(module.title.isEmpty, "\(module.rawValue) has no title")
            XCTAssertFalse(module.subtitle.isEmpty, "\(module.rawValue) has no subtitle")
            XCTAssertTrue(
                module.title.containsArabic,
                "\(module.rawValue) title is not Arabic: \(module.title)"
            )
        }
    }

    func testEveryModuleHasAnIcon() {
        for module in LearningModule.allCases {
            XCTAssertFalse(module.icon.isEmpty, "\(module.rawValue) has no icon")
        }
    }

    /// The home grid ships the six spec'd modules. `voiceBuddy` is future work and
    /// renders separately as a locked tile, so it must not appear here.
    func testAvailableModulesMatchSpec() {
        XCTAssertEqual(LearningModule.available.count, 6)
        XCTAssertFalse(LearningModule.available.contains(.voiceBuddy))
    }

    func testModuleIdentifiersAreUnique() {
        let ids = LearningModule.allCases.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "duplicate module identifiers")
    }
}

private extension String {
    /// True when the string contains at least one character in the Arabic block.
    var containsArabic: Bool {
        unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
    }
}
