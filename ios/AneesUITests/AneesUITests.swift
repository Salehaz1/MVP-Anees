import XCTest

/// UI-level verification.
///
/// Layout mirroring is a property of the rendered hierarchy, so it cannot be
/// asserted from a unit test. These launch the app on a simulator or device and
/// therefore require Xcode.
///
/// Positional RTL assertions (back button on the right, progress filling from the
/// right, navigation pushing leftward) land in Phase 4, once there is real
/// navigation to assert against. Writing them now against a placeholder screen
/// would only assert that the placeholder is a placeholder.
final class AneesUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    func testAppLaunches() throws {
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
    }

    func testArabicWordmarkRenders() throws {
        XCTAssertTrue(
            app.staticTexts["أنيس"].waitForExistence(timeout: 5),
            "Arabic wordmark did not render"
        )
    }

    func testTaglineRenders() throws {
        XCTAssertTrue(
            app.staticTexts["تعلم العربية .. ممتع وسهل"].waitForExistence(timeout: 5),
            "Arabic tagline did not render"
        )
    }
}
