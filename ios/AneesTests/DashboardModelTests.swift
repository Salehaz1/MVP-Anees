import XCTest
@testable import Anees

/// لوحة التقدم turns one child's figures into what the screen says.
///
/// Mirrors the لوحة التقدم sections of `scripts/logic-probe/main.swift`, which
/// run without Xcode. Keep the two in step.
final class DashboardModelTests: XCTestCase {

    private func progress(
        reading: (Int, Int) = (4, 90), pronunciation: (Int, Int) = (20, 82),
        writing: (Int, Int) = (12, 87), handwriting: (Int, Int) = (6, 55),
        games: (Int, Int) = (3, 80), stories: Int = 2
    ) -> ChildProgress {
        ChildProgress(
            childId: "c1", childNumber: 1001, name: "ليان", age: 7, level: "beginner",
            points: 447, streakDays: 5, levelProgress: 0.45,
            writing: ModuleProgress(attempts: writing.0, averageScore: writing.1),
            pronunciation: ModuleProgress(attempts: pronunciation.0, averageScore: pronunciation.1),
            handwriting: ModuleProgress(attempts: handwriting.0, averageScore: handwriting.1),
            reading: ModuleProgress(attempts: reading.0, averageScore: reading.1),
            gamesPlayed: games.0, bestGameAccuracy: games.1, storiesCreated: stories,
            weeklyActivity: [], commonErrors: [], achievementsEarned: 1, totalMinutes: 40
        )
    }

    private func day(_ index: Int, activities: Int, minutes: Int) -> DailyActivity {
        DailyActivity(
            day: "2026-11-\(10 + index)", label: "يوم\(index)",
            activities: activities, minutes: minutes, seconds: minutes * 60
        )
    }

    // MARK: - Activities

    func testActivitiesFollowTheRingsOrder() {
        XCTAssertEqual(progress().activities.map(\.module), LearningModule.available)
    }

    func testStandingsUseWordsNotPercentages() {
        let standings = Dictionary(
            uniqueKeysWithValues: progress().activities.map { ($0.module, $0.standing) }
        )
        XCTAssertEqual(standings[.reading], .excellent)
        XCTAssertEqual(standings[.pronunciation], .good)
        XCTAssertEqual(standings[.handwriting], .practising)

        for standing in [ActivityProgress.Standing.notStarted, .practising, .good, .excellent] {
            XCTAssertNil(
                standing.label.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789٠١٢٣٤٥٦٧٨٩%٪")),
                "a child's label must not carry a number: \(standing.label)"
            )
            for word in ["خطأ", "فشل", "ضعيف"] {
                XCTAssertFalse(standing.label.contains(word))
            }
        }
    }

    func testStandingBoundaries() {
        XCTAssertEqual(ActivityProgress(module: .reading, count: 1, score: 85).standing, .excellent)
        XCTAssertEqual(ActivityProgress(module: .reading, count: 1, score: 84).standing, .good)
        XCTAssertEqual(ActivityProgress(module: .reading, count: 1, score: 70).standing, .good)
        XCTAssertEqual(ActivityProgress(module: .reading, count: 1, score: 69).standing, .practising)
    }

    /// With no attempts the server sends an average of zero. That is "no
    /// score", not "scored nothing".
    func testNoAttemptsIsNoScore() {
        let fresh = progress(
            reading: (0, 0), pronunciation: (0, 0), writing: (0, 0),
            handwriting: (0, 0), games: (0, 0), stories: 0
        )
        XCTAssertTrue(fresh.activities.allSatisfy { $0.standing == .notStarted })
        XCTAssertTrue(fresh.activities.allSatisfy { $0.score == nil })
    }

    func testAStoryIsMadeNotMarked() {
        let story = progress().activities.first { $0.module == .story }!
        XCTAssertNil(story.score)
        XCTAssertEqual(story.countLabel, "قصتان")
        XCTAssertEqual(story.standing, .good)
    }

    // MARK: - The week

    func testWeekCountsFinishedActivitiesNotTime() {
        let week = WeekSummary([
            day(0, activities: 2, minutes: 10), day(1, activities: 0, minutes: 0),
            day(2, activities: 1, minutes: 20), day(3, activities: 0, minutes: 3),
            day(4, activities: 0, minutes: 0), day(5, activities: 3, minutes: 5),
            day(6, activities: 1, minutes: 2),
        ])
        XCTAssertEqual(week.activeDays, 4)
        XCTAssertFalse(week.days[3].isActive, "time alone is not a day of practice")
        XCTAssertEqual(week.totalMinutes, 40)
        XCTAssertEqual(week.days[2].height, 1)
        XCTAssertEqual(week.days[0].height, 0.5)
        XCTAssertTrue(week.days.last!.isToday)
        XCTAssertEqual(week.childLine, "تعلّمتَ في 4 أيام هذا الأسبوع")
    }

    func testAnEmptyWeekDividesByNothing() {
        let week = WeekSummary((0..<7).map { day($0, activities: 0, minutes: 0) })
        XCTAssertTrue(week.isEmpty)
        XCTAssertTrue(week.days.allSatisfy { $0.height == 0 })
    }

    // MARK: - The summary card

    func testSummaryCardStates() {
        func insights(_ status: ChildInsights.Status, strengths: [String] = [], graded: Int = 0) -> ChildInsights {
            ChildInsights(
                status: status, strengths: strengths, practice: [],
                parentSummary: nil, parentTips: [], gradedAttempts: graded, attemptsNeeded: 5
            )
        }
        XCTAssertEqual(InsightCard(nil, failed: false), .loading)
        XCTAssertEqual(InsightCard(nil, failed: true), .unavailable)
        XCTAssertEqual(
            InsightCard(insights(.ready, strengths: ["أحسنت!"]), failed: false),
            .ready(strengths: ["أحسنت!"], practice: [])
        )
        XCTAssertEqual(InsightCard(insights(.ready), failed: false), .unavailable)
        XCTAssertEqual(
            InsightCard(insights(.notEnough, graded: 3), failed: false), .notEnough(remaining: 2)
        )
    }

    // MARK: - The parent gate

    func testParentGateAcceptsEveryDigitSet() {
        let gate = ParentGate(first: 6, second: 7)
        XCTAssertEqual(gate.answer, 42)
        XCTAssertTrue(gate.accepts("42"))
        XCTAssertTrue(gate.accepts(" ٤٢ "), "Arabic-Indic")
        XCTAssertTrue(gate.accepts("۴۲"), "Persian")
        XCTAssertFalse(gate.accepts("13"), "the sum is not the answer")
        XCTAssertFalse(gate.accepts("41"))
        XCTAssertFalse(gate.accepts(""))
        XCTAssertFalse(gate.accepts("42a"))
    }

    func testTheQuestionIsWordsNotDigits() {
        let gate = ParentGate(first: 6, second: 7)
        XCTAssertEqual(gate.question, "كم يساوي ستة في سبعة؟")
        XCTAssertNil(gate.question.rangeOfCharacter(from: .decimalDigits))
    }

    func testEveryQuestionIsAMultiplicationAboveTwo() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            let gate = ParentGate(using: &generator)
            XCTAssertTrue(ParentGate.operands.contains(gate.first))
            XCTAssertTrue(ParentGate.operands.contains(gate.second))
            XCTAssertGreaterThanOrEqual(gate.first, 3)
            XCTAssertEqual(gate.answer, gate.first * gate.second)
            XCTAssertNil(gate.question.rangeOfCharacter(from: .decimalDigits))
            XCTAssertTrue(gate.accepts(String(gate.answer)))
        }
    }

    func testAWrongAnswerBringsANewQuestion() {
        var generator = SystemRandomNumberGenerator()
        var gate = ParentGate(using: &generator)
        for _ in 0..<200 {
            let next = gate.next(using: &generator)
            XCTAssertNotEqual(next.answer, gate.answer, "the answer just tried must not work again")
            gate = next
        }
    }

    // MARK: - Per child

    func testChildNumberHasNoThousandsSeparator() {
        let child = Child(
            id: "c", number: 1001, parentId: "p", name: "ليان", age: 7,
            avatar: .rabbit, level: .beginner
        )
        XCTAssertEqual(child.numberLabel, "الرقم \u{2066}1001\u{2069}")
    }

    @MainActor
    func testGamesStarsBelongToOneChild() {
        let defaults = UserDefaults(suiteName: "anees.games.tests.children")!
        defaults.removePersistentDomain(forName: "anees.games.tests.children")
        defer { defaults.removePersistentDomain(forName: "anees.games.tests.children") }

        let first = GamesProgress(childId: "child-a", defaults: defaults)
        let second = GamesProgress(childId: "child-b", defaults: defaults)
        first.record(.wordGuess, score: 40, stars: 3)

        XCTAssertEqual(first.stars(for: .wordGuess), 3)
        XCTAssertEqual(second.stars(for: .wordGuess), 0)
    }

    // MARK: - Time

    func testStopwatchCountsForegroundTimeOnly() {
        let noon = Date(timeIntervalSince1970: 1_800_000_000)
        var watch = ActivityStopwatch()
        watch.start(at: noon)
        watch.pause(at: noon.addingTimeInterval(40))
        watch.start(at: noon.addingTimeInterval(400))

        XCTAssertEqual(watch.elapsed(at: noon.addingTimeInterval(430)), 70)
        XCTAssertEqual(watch.reportable(at: noon.addingTimeInterval(430)), 70)
    }

    func testStopwatchIgnoresMisTapsAndCapsALongSitting() {
        let noon = Date(timeIntervalSince1970: 1_800_000_000)
        var watch = ActivityStopwatch()
        watch.start(at: noon)
        XCTAssertNil(watch.reportable(at: noon.addingTimeInterval(3)))
        XCTAssertEqual(
            watch.reportable(at: noon.addingTimeInterval(9000)), ActivityStopwatch.maximumSeconds
        )
    }
}
