import Foundation

/// Arabic locale configuration.
///
/// Anees is Arabic-first: the app is not "translated into" Arabic, it is written
/// in it. This type is the single place that decides how Arabic numbers, dates,
/// and weeks are rendered, so those decisions cannot drift between screens.
enum AppLocale {

    /// `ar_SA` with the **Latin** numbering system pinned.
    ///
    /// This matters more than it looks. An unqualified Arabic locale renders
    /// digits as Eastern Arabic-Indic (٠١٢٣٤٥٦٧٨٩) on many configurations, but
    /// every approved Anees mockup shows Western digits — "60%", "48", "٪87" as
    /// 87. The `@numbers=latn` keyword pins that, so a score reads the same on a
    /// device set to Saudi Arabia as on one set to Egypt.
    ///
    /// If the product later wants Eastern digits, change it here and nowhere else.
    static let identifier = "ar_SA@numbers=latn"

    static let locale = Locale(identifier: identifier)

    /// Gregorian calendar with a **Saturday** week start.
    ///
    /// The parent dashboard's weekly activity chart runs سبت → جمعة. ICU reports
    /// Sunday as the first weekday for `ar_SA`, which would shift every bar by one
    /// column, so the week start is set explicitly rather than inherited.
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        calendar.firstWeekday = 7 // Saturday
        return calendar
    }

    /// Weekday labels for the activity chart, in display order (Saturday first).
    static let weekdaySymbols = ["سبت", "أحد", "اثنين", "ثلاثاء", "أربعاء", "خميس", "جمعة"]

    // MARK: - Formatters
    //
    // `NumberFormatter` allocation is not cheap and these are called inside view
    // bodies, so each is built once.

    /// Whole numbers — points, streak days, question counts.
    static let count: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter
    }()

    /// Percentages shown to a child or parent — always whole, never "86.7%".
    ///
    /// The percent symbol is pinned to the Western `%`. Left to itself, `ar_SA`
    /// emits U+066A ARABIC PERCENT SIGN (٪), which is typographically correct
    /// Arabic but contradicts the approved mockups — the parent dashboard and the
    /// home streak both show `87%` and `60%`. Pinning it here keeps the rendered
    /// value identical to the design, and keeps the symbol consistent with the
    /// Latin digits already chosen above.
    ///
    /// To adopt Arabic-native percent notation later, delete the `percentSymbol`
    /// line — everything downstream follows.
    static let percent: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .percent
        formatter.maximumFractionDigits = 0
        formatter.percentSymbol = "%"
        return formatter
    }()

    /// Long dates — "٢٤ أغسطس ٢٠٢٦" rendered with Latin digits.
    static let longDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.dateStyle = .long
        formatter.timeStyle = .none
        return formatter
    }()

    /// Short dates for history rows.
    static let shortDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.dateStyle = .short
        formatter.timeStyle = .none
        return formatter
    }()
}

// MARK: - Convenience

extension Int {
    /// "48" — locale-correct, Latin digits.
    var arabicCount: String {
        AppLocale.count.string(from: NSNumber(value: self)) ?? String(self)
    }
}

extension Double {
    /// Renders a 0...1 fraction as a whole percentage: `0.87` → "87%".
    var arabicPercent: String {
        let clamped = min(max(self, 0), 1)
        return AppLocale.percent.string(from: NSNumber(value: clamped))
            ?? "\(Int(clamped * 100))%"
    }
}

extension Date {
    var arabicLongDate: String { AppLocale.longDate.string(from: self) }
    var arabicShortDate: String { AppLocale.shortDate.string(from: self) }
}
