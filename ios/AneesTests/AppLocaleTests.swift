import XCTest
@testable import Anees

/// Locale correctness for Arabic.
///
/// These guard the decisions in `AppLocale` that are invisible until they are
/// wrong on a device configured differently from the developer's.
final class AppLocaleTests: XCTestCase {

    // MARK: - Numbering system

    /// The whole point of pinning `@numbers=latn`. Without it, `ar_SA` renders
    /// Eastern Arabic-Indic digits and every score in the app changes shape.
    func testCountsUseWesternDigits() {
        XCTAssertEqual(48.arabicCount, "48")
        XCTAssertEqual(0.arabicCount, "0")
        XCTAssertEqual(1234.arabicCount, "1,234")
    }

    func testPercentagesUseWesternDigitsAndNoFraction() {
        XCTAssertEqual(0.87.arabicPercent, "87%")
        XCTAssertEqual(0.6.arabicPercent, "60%")
        XCTAssertEqual(1.0.arabicPercent, "100%")
    }

    func testPercentagesClampOutOfRangeInput() {
        XCTAssertEqual(1.4.arabicPercent, "100%")
        XCTAssertEqual((-0.2).arabicPercent, "0%")
    }

    func testNoEasternArabicIndicDigitsLeakThrough() {
        let easternDigits = CharacterSet(charactersIn: "٠١٢٣٤٥٦٧٨٩")
        let samples = [7.arabicCount, 0.87.arabicPercent, 1234.arabicCount]

        for sample in samples {
            XCTAssertNil(
                sample.rangeOfCharacter(from: easternDigits),
                "\(sample) contains Eastern Arabic-Indic digits; the locale's numbering system is not pinned to latn"
            )
        }
    }

    // MARK: - Calendar

    /// The parent dashboard's weekly chart runs سبت → جمعة. ICU reports Sunday as
    /// first weekday for ar_SA, which would shift every bar one column.
    func testWeekStartsOnSaturday() {
        XCTAssertEqual(AppLocale.calendar.firstWeekday, 7)
    }

    func testWeekdaySymbolsAreOrderedFromSaturday() {
        XCTAssertEqual(AppLocale.weekdaySymbols.count, 7)
        XCTAssertEqual(AppLocale.weekdaySymbols.first, "سبت")
        XCTAssertEqual(AppLocale.weekdaySymbols.last, "جمعة")
    }

    // MARK: - Locale identity

    func testLocaleIsArabic() {
        XCTAssertEqual(AppLocale.locale.language.languageCode?.identifier, "ar")
    }
}
