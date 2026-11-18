import Foundation

// لوحة التقدم, as values.
//
// Nothing in this file draws anything. It turns what the server sent into what
// the screen says — which activity has how many stars, how many days were
// active, what the summary card should read — so that those decisions are
// asserted by `scripts/logic-probe` rather than read off a simulator.
//
// Every value here is built from one `ChildProgress`, and a `ChildProgress` is
// one child's. There is no place in this file where two children's figures
// could meet.

// MARK: - Activities

/// One activity's progress, for one child.
struct ActivityProgress: Identifiable, Equatable {

    /// How the child is doing, in words rather than a percentage.
    ///
    /// The child's view shows this and never the number behind it. "في تقدّم"
    /// is true of a child scoring 40% and does not tell them they are behind;
    /// "40%" tells them exactly that, every time they open the screen.
    enum Standing: Int, Comparable {
        case notStarted
        case practising
        case good
        case excellent

        static func < (a: Standing, b: Standing) -> Bool { a.rawValue < b.rawValue }

        var label: String {
            switch self {
            case .notStarted: return "لم تبدأ بعد"
            case .practising: return "في تقدّم"
            case .good:       return "جيد جدًا"
            case .excellent:  return "ممتاز"
            }
        }

        /// Out of three, the same scale the games use.
        var stars: Int { rawValue }
    }

    let module: LearningModule
    /// Attempts, sessions, rounds, or stories — whatever this activity counts.
    let count: Int
    /// 0…100. `nil` when there is nothing to grade: no attempts yet, or
    /// اصنع قصتك, where a story is made rather than marked.
    let score: Int?

    var id: String { module.id }

    var standing: Standing {
        guard count > 0 else { return .notStarted }
        // A story has no score. Having made one is itself the achievement, and
        // making several is doing well at it.
        guard let score else {
            return count >= 5 ? .excellent : (count >= 2 ? .good : .practising)
        }
        switch score {
        case 85...: return .excellent
        case 70..<85: return .good
        default: return .practising
        }
    }

    /// "12 محاولة" — the count with the noun this activity counts in.
    var countLabel: String {
        switch module {
        case .reading:
            return count.arabicCounted(
                singular: "جلسة", dual: "جلستان", plural: "جلسات", accusative: "جلسة"
            )
        case .game:
            return count.arabicCounted(
                singular: "جولة", dual: "جولتان", plural: "جولات", accusative: "جولة"
            )
        case .story:
            return count.arabicCounted(
                singular: "قصة", dual: "قصتان", plural: "قصص", accusative: "قصة"
            )
        default:
            return count.arabicCounted(
                singular: "محاولة", dual: "محاولتان", plural: "محاولات", accusative: "محاولة"
            )
        }
    }

    /// What the score measures, for the parent's view.
    var scoreCaption: String? {
        guard score != nil else { return nil }
        // The game reports the child's best round, not their average: one bad
        // round should not pull down a result they have already reached.
        return module == .game ? "أفضل نتيجة" : "المتوسط"
    }
}

extension ChildProgress {
    /// The six activities, in the order they sit on the home screen's ring.
    var activities: [ActivityProgress] {
        LearningModule.available.map { module in
            switch module {
            case .reading:
                return graded(module, reading.attempts, reading.averageScore)
            case .pronunciation:
                return graded(module, pronunciation.attempts, pronunciation.averageScore)
            case .writing:
                return graded(module, writing.attempts, writing.averageScore)
            case .handwriting:
                return graded(module, handwriting.attempts, handwriting.averageScore)
            case .game:
                return graded(module, gamesPlayed, bestGameAccuracy)
            case .story, .voiceBuddy:
                return ActivityProgress(module: module, count: storiesCreated, score: nil)
            }
        }
    }

    private func graded(_ module: LearningModule, _ count: Int, _ score: Int) -> ActivityProgress {
        // With no attempts the server sends an average of zero. That is "no
        // score", not "scored nothing".
        ActivityProgress(
            module: module, count: count,
            score: count > 0 ? min(max(score, 0), 100) : nil
        )
    }
}

// MARK: - The week

/// The last seven days, oldest first, as the chart draws them.
struct WeekSummary: Equatable {

    struct Day: Identifiable, Equatable {
        let id: String
        let label: String
        let minutes: Int
        /// At least one activity was finished that day.
        let isActive: Bool
        let isToday: Bool
        /// 0…1 of the tallest bar in this week.
        let height: Double
    }

    let days: [Day]

    init(_ activity: [DailyActivity]) {
        let tallest = activity.map(\.minutes).max() ?? 0
        days = activity.enumerated().map { index, day in
            Day(
                id: day.day,
                label: day.label,
                minutes: day.minutes,
                isActive: day.isActive,
                // The server sends seven days ending today.
                isToday: index == activity.count - 1,
                height: tallest > 0 ? Double(day.minutes) / Double(tallest) : 0
            )
        }
    }

    var activeDays: Int { days.filter(\.isActive).count }
    var totalMinutes: Int { days.reduce(0) { $0 + $1.minutes } }
    var isEmpty: Bool { activeDays == 0 && totalMinutes == 0 }

    /// "تعلّمتَ في 4 أيام هذا الأسبوع" — for the child.
    var childLine: String {
        switch activeDays {
        case 0:  return "لم تبدأ هذا الأسبوع بعد. هيّا نبدأ اليوم!"
        case 1:  return "تعلّمتَ في يوم واحد هذا الأسبوع"
        case 2:  return "تعلّمتَ في يومين هذا الأسبوع"
        case 7:  return "تعلّمتَ كل يوم هذا الأسبوع! رائع"
        default: return "تعلّمتَ في \(activeDays.arabicCount) أيام هذا الأسبوع"
        }
    }

    /// "4 أيام · 37 دقيقة" — for the parent.
    var parentLine: String {
        "\(activeDays.arabicDays) من 7 · \(totalMinutes.arabicMinutes)"
    }
}

// MARK: - The summary card

/// What the owl's card says, whichever way the request went.
enum InsightCard: Equatable {
    case loading
    case ready(strengths: [String], practice: [String])
    /// Not enough activity yet. Carries how many more are needed.
    case notEnough(remaining: Int)
    case unavailable

    init(_ insights: ChildInsights?, failed: Bool) {
        guard let insights else {
            self = failed ? .unavailable : .loading
            return
        }
        switch insights.status {
        case .ready where !insights.strengths.isEmpty:
            self = .ready(strengths: insights.strengths, practice: insights.practice)
        case .notEnough:
            self = .notEnough(
                remaining: max(insights.attemptsNeeded - insights.gradedAttempts, 1)
            )
        default:
            self = .unavailable
        }
    }

    /// The line shown when there is no summary to show.
    var message: String? {
        switch self {
        case .loading:
            return "أنيس يقرأ تقدّمك…"
        case .ready:
            return nil
        case .notEnough(let remaining):
            let activities = remaining.arabicCounted(
                singular: "نشاطًا واحدًا", dual: "نشاطين", plural: "أنشطة", accusative: "نشاطًا"
            )
            return "أكمل \(activities) ليكتب لك أنيس ملخصًا عمّا تجيده."
        case .unavailable:
            return "أنيس مشغول قليلًا الآن. اسحب الصفحة إلى الأسفل للمحاولة مرة أخرى."
        }
    }
}

// MARK: - The parent gate

/// The question a parent answers before anything a child should not do alone:
/// the parent view, plans, purchase, restore, managing the subscription,
/// credits, choosing active children, and every link out of the app.
///
/// A multiplication with both numbers written as Arabic words — "كم يساوي ستة
/// في سبعة؟". A child who can read digits and add can often pass a sum; reading
/// two number words and multiplying them is past the app's 6–11 audience
/// without being a chore for an adult. Each wrong answer brings a new question
/// (`next`), so guessing one question's answer does not work either.
///
/// The answer may be typed in Western, Arabic-Indic or Persian digits.
struct ParentGate: Hashable {
    let first: Int
    let second: Int

    var answer: Int { first * second }

    /// The operands' range: from three, so no question is a times-one or
    /// times-two a younger child knows by heart.
    static let operands = 3...9

    static let words = [
        3: "ثلاثة", 4: "أربعة", 5: "خمسة", 6: "ستة", 7: "سبعة", 8: "ثمانية", 9: "تسعة",
    ]

    /// "كم يساوي ستة في سبعة؟" — words, no digits.
    var question: String {
        "كم يساوي \(Self.words[first] ?? "") في \(Self.words[second] ?? "")؟"
    }

    init(first: Int, second: Int) {
        precondition(Self.operands.contains(first) && Self.operands.contains(second))
        self.first = first
        self.second = second
    }

    init<Generator: RandomNumberGenerator>(using generator: inout Generator) {
        first = Int.random(in: Self.operands, using: &generator)
        second = Int.random(in: Self.operands, using: &generator)
    }

    static func random() -> ParentGate {
        var generator = SystemRandomNumberGenerator()
        return ParentGate(using: &generator)
    }

    /// A different question, for the next attempt — never the same product,
    /// so an answer seen once is no use the second time.
    func next<Generator: RandomNumberGenerator>(using generator: inout Generator) -> ParentGate {
        var candidate = ParentGate(using: &generator)
        while candidate.answer == answer {
            candidate = ParentGate(using: &generator)
        }
        return candidate
    }

    func next() -> ParentGate {
        var generator = SystemRandomNumberGenerator()
        return next(using: &generator)
    }

    /// Whether `input` is the answer. Accepts either digit set — the keyboard a
    /// parent gets depends on their phone, not on this app.
    func accepts(_ input: String) -> Bool {
        let western = input.unicodeScalars.compactMap { scalar -> Character? in
            switch scalar.value {
            case 0x30...0x39: return Character(scalar)
            case 0x0660...0x0669: return Character(UnicodeScalar(scalar.value - 0x0660 + 0x30)!)
            case 0x06F0...0x06F9: return Character(UnicodeScalar(scalar.value - 0x06F0 + 0x30)!)
            default: return nil
            }
        }
        // Anything that was not a digit or a space means it was not an answer.
        let stray = input.unicodeScalars.contains { scalar in
            !CharacterSet.whitespacesAndNewlines.contains(scalar)
                && !(0x30...0x39).contains(scalar.value)
                && !(0x0660...0x0669).contains(scalar.value)
                && !(0x06F0...0x06F9).contains(scalar.value)
        }
        guard !stray, !western.isEmpty else { return false }
        return Int(String(western)) == answer
    }
}

// MARK: - The child's number

extension Child {
    /// "الرقم 1001". No thousands separator: it is a label, not a quantity, and
    /// "1,001" reads as one thousand and one of something.
    var numberLabel: String? {
        number.map { "الرقم \(String($0).forcedLTR)" }
    }
}

// MARK: - The streak label

extension Int {
    /// The word under a streak count: the number is shown above it, so this is
    /// the noun alone, agreeing with it the way Arabic counts.
    ///
    ///     1 يوم · 2 يومان · 3 أيام متتالية · 12 يومًا متتاليًا · 100 يوم متتالٍ
    var streakNoun: String {
        let n = abs(self)
        let lastTwo = n % 100
        switch n {
        case 1: return "يوم"
        case 2: return "يومان"
        default:
            if (3...10).contains(lastTwo) || n == 0 { return "أيام متتالية" }
            if (11...99).contains(lastTwo) { return "يومًا متتاليًا" }
            return "يوم متتالٍ"
        }
    }
}
