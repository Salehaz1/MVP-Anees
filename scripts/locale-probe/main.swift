// Executable mirror of the locale assertions in ios/AneesTests/AppLocaleTests.swift.
//
// Why this exists as well as the XCTest suite: neither XCTest nor Swift Testing
// ships with Xcode Command Line Tools, so the real suite cannot run until Xcode
// is installed. Number and date rendering is exactly the kind of logic that is
// environment-dependent and invisible until it is wrong on a device — this
// caught `ar_SA` emitting U+066A (٪) instead of `%`. Compiled as a plain
// executable, it runs anywhere Swift does.
//
// Keep in sync with AppLocaleTests. Run via ./scripts/verify-locale.sh
import Foundation

var failures = 0

func check(_ label: String, _ actual: String, _ expected: String) {
    if actual == expected {
        print("  pass  \(label) → \"\(actual)\"")
    } else {
        print("  FAIL  \(label) → got \"\(actual)\", expected \"\(expected)\"")
        failures += 1
    }
}

func check(_ label: String, _ actual: Int, _ expected: Int) {
    if actual == expected {
        print("  pass  \(label) → \(actual)")
    } else {
        print("  FAIL  \(label) → got \(actual), expected \(expected)")
        failures += 1
    }
}

print("Locale: \(AppLocale.locale.identifier)\n")

print("Counts use Western digits")
check("48", 48.arabicCount, "48")
check("0", 0.arabicCount, "0")
check("1234", 1234.arabicCount, "1,234")

print("\nPercentages are whole, Western digits, Western % sign")
check("0.87", 0.87.arabicPercent, "87%")
check("0.60", 0.6.arabicPercent, "60%")
check("1.00", 1.0.arabicPercent, "100%")

print("\nPercentages clamp out-of-range input")
check("1.4", 1.4.arabicPercent, "100%")
check("-0.2", (-0.2).arabicPercent, "0%")

print("\nNo Eastern Arabic-Indic digits leak through")
let eastern = CharacterSet(charactersIn: "٠١٢٣٤٥٦٧٨٩")
for sample in [7.arabicCount, 0.87.arabicPercent, 1234.arabicCount] {
    if sample.rangeOfCharacter(from: eastern) == nil {
        print("  pass  \"\(sample)\"")
    } else {
        print("  FAIL  \"\(sample)\" contains Eastern Arabic-Indic digits")
        failures += 1
    }
}

print("\nCalendar starts the week on Saturday")
check("firstWeekday", AppLocale.calendar.firstWeekday, 7)
check("first symbol", AppLocale.weekdaySymbols.first ?? "", "سبت")
check("last symbol", AppLocale.weekdaySymbols.last ?? "", "جمعة")
check("symbol count", AppLocale.weekdaySymbols.count, 7)

print("\nLocale is Arabic")
check("language", AppLocale.locale.language.languageCode?.identifier ?? "", "ar")

print("")
if failures == 0 {
    print("PASS — all locale checks passed.")
} else {
    print("FAIL — \(failures) check(s) failed.")
    exit(1)
}
