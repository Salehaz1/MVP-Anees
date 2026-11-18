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

    /// Arabic counted nouns take five forms, not English's two.
    ///
    ///     1        يوم        singular, numeral dropped
    ///     2        يومان      dual, numeral dropped
    ///     3–10     ٣ أيام     plural of paucity
    ///     11–99    ١١ يومًا    singular accusative
    ///     100+     ١٠٠ يوم    singular
    ///
    /// The band is decided by the last two digits, so 103 behaves like 3 and
    /// 111 like 11. Writing "٢ أيام" or "١١ أيام" is what marks an interface as
    /// translated rather than written in Arabic — the opposite of this product.
    func arabicCounted(
        singular: String,
        dual: String,
        plural: String,
        accusative: String
    ) -> String {
        let n = abs(self)
        let lastTwo = n % 100
        switch n {
        case 0:
            return "\(arabicCount) \(plural)"
        case 1:
            return singular
        case 2:
            return dual
        default:
            if (3...10).contains(lastTwo) {
                return "\(arabicCount) \(plural)"
            }
            if (11...99).contains(lastTwo) {
                return "\(arabicCount) \(accusative)"
            }
            return "\(arabicCount) \(singular)"
        }
    }

    /// "يوم" · "يومان" · "٣ أيام" · "١١ يومًا"
    var arabicDays: String {
        arabicCounted(
            singular: "يوم", dual: "يومان", plural: "أيام", accusative: "يومًا"
        )
    }

    /// "سنة" · "سنتان" · "٦ سنوات" · "١١ سنة"
    ///
    /// The 11–99 band matters here: the app's audience is 6–11, so an
    /// eleven-year-old was being shown "11 سنوات".
    var arabicYears: String {
        arabicCounted(
            singular: "سنة", dual: "سنتان", plural: "سنوات", accusative: "سنة"
        )
    }

    /// "نقطة" · "نقطتان" · "٣ نقاط" · "٣٢٠ نقطة"
    var arabicPoints: String {
        arabicCounted(
            singular: "نقطة", dual: "نقطتان", plural: "نقاط", accusative: "نقطة"
        )
    }

    /// "دقيقة" · "دقيقتان" · "٣ دقائق" · "٤٥ دقيقة"
    var arabicMinutes: String {
        arabicCounted(
            singular: "دقيقة", dual: "دقيقتان", plural: "دقائق", accusative: "دقيقة"
        )
    }

    /// The streak phrase, with the adjective agreeing with the counted noun:
    /// "يومان متتاليان", not "يومان متتالية".
    ///
    /// A one-day streak drops the adjective — nothing is consecutive yet.
    var arabicConsecutiveDays: String {
        let n = abs(self)
        let lastTwo = n % 100
        switch n {
        case 1:
            return "يوم واحد"
        case 2:
            return "يومان متتاليان"
        default:
            if (11...99).contains(lastTwo) {
                return "\(arabicCount) يومًا متتاليًا"
            }
            return "\(arabicCount) أيام متتالية"
        }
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
