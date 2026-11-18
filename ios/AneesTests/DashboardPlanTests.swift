import XCTest
@testable import Anees

// MARK: - What the server answers, in its own JSON

enum DashboardFixtures {
    static func progress(locked: Bool) -> String {
        let errors = locked ? "[]" : """
        [{"category":"hamza","title":"الهمزة في أول الكلمة","hint":"اقرأ مع طفلك كلمات تبدأ بـ أ وإ","occurrences":9,
          "examples":[{"wrong":"الى","correct":"إلى"},{"wrong":"اكلت","correct":"أكلت"}]},
         {"category":"taa","title":"التاء المربوطة والهاء","hint":"انطقا آخر الكلمة معًا","occurrences":4,
          "examples":[{"wrong":"مدرسه","correct":"مدرسة"}]}]
        """
        let lockedFeatures = locked ? #"["dashboard_ai_summary","dashboard_advanced","weekly_report"]"# : "[]"
        return """
        {"child_id":"c1","child_number":1001,"name":"ليان","age":7,"level":"beginner","points":447,
         "streak_days":5,"level_progress":0.45,
         "writing":{"attempts":12,"average_score":87},"pronunciation":{"attempts":20,"average_score":62},
         "handwriting":{"attempts":6,"average_score":79},"reading":{"attempts":4,"average_score":90},
         "games_played":3,"best_game_accuracy":80,"stories_created":2,
         "weekly_activity":[
           {"day":"2026-11-12","label":"خميس","activities":1,"minutes":4,"seconds":240},
           {"day":"2026-11-13","label":"جمعة","activities":0,"minutes":0,"seconds":0},
           {"day":"2026-11-14","label":"سبت","activities":2,"minutes":9,"seconds":540},
           {"day":"2026-11-15","label":"أحد","activities":3,"minutes":12,"seconds":720},
           {"day":"2026-11-16","label":"اثنين","activities":0,"minutes":2,"seconds":120},
           {"day":"2026-11-17","label":"ثلاثاء","activities":2,"minutes":7,"seconds":420},
           {"day":"2026-11-18","label":"أربعاء","activities":3,"minutes":11,"seconds":660}],
         "common_errors":\(errors),"achievements_earned":4,"total_minutes":180,
         "locked_features":\(lockedFeatures)}
        """
    }

    static let insights = """
    {"status":"ready","strengths":["أنت تقرأ القصص بتركيز رائع!"],"practice":["لنتمرّن معًا على حرف الضاد."],
     "parent_summary":"ليان تتقدّم جيدًا في القراءة بمتوسط 90%، وتحتاج إلى تمرين على نطق بعض الحروف.",
     "parent_tips":["اقرأ معها قصة قصيرة كل مساء.","ردّدا معًا الحروف المتقاربة في النطق."],
     "generated_at":"2026-11-18T08:00:00.000000+00:00","graded_attempts":42,"attempts_needed":3}
    """

    static let report = """
    {"start":"2026-11-12","end":"2026-11-18","minutes":45,"previous_minutes":32,"active_days":6,
     "previous_active_days":4,"activities":11,"previous_activities":7,"points":120,
     "modules":[
       {"module":"reading","attempts":2,"previous_attempts":1,"average_score":90,"previous_average_score":80},
       {"module":"writing","attempts":3,"previous_attempts":2,"average_score":88,"previous_average_score":75},
       {"module":"pronunciation","attempts":4,"previous_attempts":3,"average_score":58,"previous_average_score":61},
       {"module":"handwriting","attempts":0,"previous_attempts":1,"average_score":null,"previous_average_score":70},
       {"module":"game","attempts":2,"previous_attempts":0,"average_score":80,"previous_average_score":null},
       {"module":"story","attempts":0,"previous_attempts":0,"average_score":null,"previous_average_score":null}],
     "most_practised":"pronunciation","strongest":"reading","needs_practice":"pronunciation"}
    """

    static func decode<T: Decodable>(_ type: T.Type, _ json: String) -> T {
        try! JSONDecoder.api.decode(T.self, from: Data(json.utf8))
    }
}

/// Answers by path, and records which paths were asked for.
final class DashboardServer: URLProtocol {
    nonisolated(unsafe) static var routes: [String: (Int, String)] = [:]
    nonisolated(unsafe) static var asked: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url?.path ?? ""
        Self.asked.append(path)
        let (status, body) = Self.routes.first { path.hasSuffix($0.key) }?.value
            ?? (404, #"{"code":"not_found","message":"x"}"#)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func api(free: Bool) -> AneesAPI {
        routes = [
            "progress/child/c1": (200, DashboardFixtures.progress(locked: free)),
            "progress/insights": free
                ? (403, #"{"code":"feature_locked","message":"x"}"#)
                : (200, DashboardFixtures.insights),
            "progress/weekly-report": free
                ? (403, #"{"code":"feature_locked","message":"x"}"#)
                : (200, DashboardFixtures.report),
        ]
        asked = []
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DashboardServer.self]
        return AneesAPI(baseURL: URL(string: "https://anees.test")!,
                        session: URLSession(configuration: configuration), tokenProvider: { "t" })
    }
}

// MARK: - Tests

final class WeeklyReportCopyTests: XCTestCase {
    private let report = DashboardFixtures.decode(WeeklyReport.self, DashboardFixtures.report)

    func testChangesAreWordedAgainstTheSevenDaysBefore() {
        XCTAssertEqual(WeeklyReportCopy.minutesChange(report), "أكثر بـ13 دقيقةً من الأيام السبعة السابقة")
        XCTAssertEqual(WeeklyReportCopy.daysChange(report), "أكثر بيومين من الأيام السبعة السابقة")
        XCTAssertEqual(WeeklyReportCopy.activitiesChange(report), "أكثر بـ4 أنشطة من الأيام السبعة السابقة")
        XCTAssertEqual(WeeklyReportCopy.change(5, 5) { $0.arabicCount }, "مثل الأيام السبعة السابقة")
        XCTAssertTrue(WeeklyReportCopy.change(2, 5) { $0.arabicCount }.hasPrefix("أقل"))
    }

    func testPerActivityLines() {
        let writing = report.modules[1]
        XCTAssertEqual(WeeklyReportCopy.attempts(writing), "3 محاولات · 2 في الأيام السابقة")
        XCTAssertEqual(WeeklyReportCopy.score(writing), "\("88%".forcedLTR) · كان \("75%".forcedLTR)")
        XCTAssertNil(WeeklyReportCopy.score(report.modules[5]), "no score, no figure")
        XCTAssertEqual(WeeklyReportCopy.attempts(ModuleWeek(module: "game", attempts: 1, previousAttempts: 0,
                                                           averageScore: nil, previousAverageScore: nil)),
                       "محاولة واحدة · 0 في الأيام السابقة")
    }

    func testAnActivityIsNamedOnceEvenWhenItHasTwoRoles() {
        // The fixture: pronunciation is both the most practised and the one
        // needing practice; reading scored best.
        let lines = WeeklyReportCopy.highlights(report)
        XCTAssertEqual(lines, [
            "الأكثر ممارسة، ويحتاج إلى مزيد من التدريب: تحسين النطق",
            "الأفضل نتيجة: رفيق القراءة",
        ])
        XCTAssertEqual(lines.filter { $0.contains("تحسين النطق") }.count, 1)
    }

    func testEachRoleCombination() {
        func report(most: String?, strongest: String?, needs: String?) -> WeeklyReport {
            WeeklyReport(start: "2026-11-12", end: "2026-11-18", minutes: 1, previousMinutes: 0,
                         activeDays: 1, previousActiveDays: 0, activities: 1, previousActivities: 0,
                         points: 0, modules: [], mostPractised: most, strongest: strongest, needsPractice: needs)
        }
        XCTAssertEqual(WeeklyReportCopy.highlights(report(most: "reading", strongest: "reading", needs: "writing")),
                       ["الأكثر ممارسة والأفضل نتيجة: رفيق القراءة", "يحتاج إلى تدريب: تصحيح الكتابة"])
        XCTAssertEqual(WeeklyReportCopy.highlights(report(most: "game", strongest: "reading", needs: "writing")),
                       ["الأكثر ممارسة: لعبة الكلمات", "الأفضل نتيجة: رفيق القراءة", "يحتاج إلى تدريب: تصحيح الكتابة"])
        XCTAssertEqual(WeeklyReportCopy.highlights(report(most: nil, strongest: nil, needs: nil)), [])
        for case_ in [report(most: "writing", strongest: "writing", needs: nil),
                      report(most: "writing", strongest: nil, needs: "writing")] {
            let lines = WeeklyReportCopy.highlights(case_)
            XCTAssertEqual(lines.count, 1, "\(lines)")
        }
    }

    func testThePeriodIsTheSevenDays() {
        XCTAssertTrue(WeeklyReportCopy.period(report).hasPrefix("آخر سبعة أيام: من 12"))
    }
}

@MainActor
final class DashboardPlanTests: XCTestCase {

    func testTheServerSaysWhichSectionsAreLocked() {
        let free = DashboardFixtures.decode(ChildProgress.self, DashboardFixtures.progress(locked: true))
        XCTAssertTrue(free.isLocked("weekly_report"))
        XCTAssertTrue(free.commonErrors.isEmpty, "withheld by the server, not just hidden")
        let plus = DashboardFixtures.decode(ChildProgress.self, DashboardFixtures.progress(locked: false))
        XCTAssertFalse(plus.isLocked("dashboard_ai_summary"))
    }

    func testFreeDoesNotAskForWhatItsPlanLeavesOut() async {
        let model = DashboardViewModel(api: DashboardServer.api(free: true), childId: "c1")
        await model.load()
        XCTAssertTrue(model.summaryIsLocked)
        XCTAssertFalse(DashboardServer.asked.contains { $0.hasSuffix("progress/insights") })
        XCTAssertFalse(DashboardServer.asked.contains { $0.hasSuffix("progress/weekly-report") })
    }

    func testPlusLoadsTheSummaryAndTheReport() async {
        let model = DashboardViewModel(api: DashboardServer.api(free: false), childId: "c1")
        await model.load()
        XCTAssertFalse(model.summaryIsLocked)
        XCTAssertEqual(model.insights?.status, .ready)
        XCTAssertEqual(model.weeklyReport.value?.minutes, 45)
    }
}
