import SwiftUI
import UIKit
import XCTest
@testable import Anees

/// Screenshots of every subscription screen and state, on whatever simulator
/// runs the tests. Off unless a folder is given:
///
///     TEST_RUNNER_ANEES_SCREENSHOTS_DIR=/path xcodebuild test … \
///       -only-testing:AneesTests/SubscriptionScreenshots
///
/// The server is a double and the prices are test values set here, in the
/// test target — the same shape StoreKit returns, never in the app.
@MainActor
final class SubscriptionScreenshots: XCTestCase {

    private var folder: URL!

    override func setUp() async throws {
        guard let path = ProcessInfo.processInfo.environment["ANEES_SCREENSHOTS_DIR"], !path.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_ANEES_SCREENSHOTS_DIR to write screenshots.")
        }
        folder = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    // MARK: Screens

    func test01Gate() async throws {
        try await shoot("01-gate", ParentGatedSheet { Text("—") })
    }

    func test02OverviewPlus() async throws {
        try await shoot("02-overview-plus", flow(.plusFamily))
    }

    func test03OverviewFreePaused() async throws {
        try await shoot("03-overview-free-one-paused", flow(.freeTwoChildren))
    }

    func test04PlansFree() async throws {
        try await shoot("04-plans-free-monthly", flow(.freeTwoChildren, start: .plans))
        try await shoot("04b-plans-free-monthly-full", flow(.freeTwoChildren, start: .plans), fullPage: true)
    }

    func test05PlansPlusAnnual() async throws {
        try await shoot("05-plans-plus-annual-full", flow(.plusFamily, start: .plans, period: "annual"), fullPage: true)
    }

    func test06Credits() async throws {
        try await shoot("06-credits", flow(.plusFamily, start: .credits))
    }

    func test07History() async throws {
        try await shoot("07-credit-history", flow(.plusFamily, start: .history))
        try await shoot("07b-credit-history-empty", flow(.freeTwoChildren, start: .history))
    }

    func test08ActiveChildren() async throws {
        try await shoot("08-active-children", flow(.freeTwoChildren, start: .activeChildren))
        try await shoot("08b-active-children-too-soon", flow(.freeTooSoon, start: .activeChildren))
    }

    func test09States() async throws {
        try await shoot("09-loading", flow(.loading))
        try await shoot("09b-error", flow(.failing))
        try await shoot("09c-prices-unavailable", flow(.freeTwoChildren, start: .plans, pricesAvailable: false))
    }

    /// The existing parent view, with the new entry to the subscription flow.
    func test10ParentViewEntry() async throws {
        let child = Child(id: "c1", number: 1001, parentId: "p", name: "ليان", age: 7,
                          avatar: .rabbit, level: .beginner, points: 447, streakDays: 5)
        let progress = ChildProgress(
            childId: "c1", childNumber: 1001, name: "ليان", age: 7, level: "beginner",
            points: 447, streakDays: 5, levelProgress: 0.45,
            writing: ModuleProgress(attempts: 12, averageScore: 87),
            pronunciation: ModuleProgress(attempts: 20, averageScore: 82),
            handwriting: ModuleProgress(attempts: 6, averageScore: 55),
            reading: ModuleProgress(attempts: 4, averageScore: 90),
            gamesPlayed: 3, bestGameAccuracy: 80, storiesCreated: 2,
            weeklyActivity: [], commonErrors: [], achievementsEarned: 1, totalMinutes: 40
        )
        let view = ParentProgressView(child: child, progress: progress, insights: nil)
            .environmentObject(AppSession(auth: MockAuthService()))
            .environmentObject(StoreService())
        try await shoot("10-parent-view-entry", view)
    }

    // MARK: Phase (e): locks and the gate

    private func entitlements(paused: Bool = false) async -> EntitlementStore {
        let api = FakeSubscriptionAPI()
        var children = [ChildPlanState(id: "c1", name: "ليان", childNumber: 1001, active: true, pausedReason: nil)]
        if paused {
            children.append(ChildPlanState(id: "c2", name: "يوسف", childNumber: 1002, active: false, pausedReason: "plan_change"))
        }
        api.state = .sample(plan: "free", status: "none", children: children)
        let store = EntitlementStore(api: api)
        await store.refresh()
        return store
    }

    private func app<V: View>(_ view: V, _ entitlements: EntitlementStore) -> some View {
        view
            .environmentObject(AppSession(auth: MockAuthService()))
            .environmentObject(StoreService())
            .environmentObject(entitlements)
            .aneesRightToLeft()
    }

    private static let api = AneesAPI(baseURL: URL(string: "https://anees.test")!, tokenProvider: { nil })

    func test11LockedActivity() async throws {
        let e = await entitlements()
        try await shoot("11-locked-activity", app(ActivityDestination(module: .story, api: Self.api, childId: "c1"), e))
    }

    func test12PausedChild() async throws {
        let e = await entitlements(paused: true)
        try await shoot("12-paused-child", app(ActivityDestination(module: .reading, api: Self.api, childId: "c2"), e))
    }

    func test13BlockedCard() async throws {
        let e = await entitlements()
        let failure = ActivityFailure(APIError.server(status: 402, code: "insufficient_credits", message: "x"))
        let view = ActivityScaffold(module: .writing, subtitle: "اكتب جملة وسنساعدك على تحسينها") {
            ActivityError(failure: failure) {}
        }
        try await shoot("13-activity-needs-parent", app(view, e))
    }

    func test14StrengthenedGate() async throws {
        let e = await entitlements()
        try await shoot("14-gate-words", app(ParentGateView(gate: ParentGate(first: 6, second: 7)) {}, e))
    }

    func test15HomeOrbitLocks() async throws {
        let e = await entitlements()
        let child = Child(id: "c1", number: 1001, parentId: "p", name: "ليان", age: 7,
                          avatar: .rabbit, level: .beginner, points: 447, streakDays: 5)
        try await shoot("15-home-orbit-locks", app(HomeView(child: child), e))
    }

    func test16AddChildAtLimit() async throws {
        let e = await entitlements()
        let session = AppSession(auth: MockAuthService())
        try await shoot("16-add-child-at-limit", app(CreateChildProfileView(session: session, isFirstChild: false), e))
    }

    // MARK: Phase (f): the dashboards

    private func plusEntitlements() async -> EntitlementStore {
        let api = FakeSubscriptionAPI()
        api.state = SubscriptionState(
            plan: "plus", displayName: "أنيس بلس", status: "active",
            productId: "com.anees.plus.monthly", period: "monthly", isTrial: false,
            expiresAt: Date().addingTimeInterval(16 * 86_400), graceUntil: nil, autoRenew: true,
            renewsToPlan: nil, maxActiveChildren: 2,
            children: [
                ChildPlanState(id: "c1", name: "ليان", childNumber: 1001, active: true, pausedReason: nil),
                ChildPlanState(id: "c2", name: "يوسف", childNumber: 1002, active: true, pausedReason: nil),
            ],
            activeCount: 2, choiceNeeded: false, canSwitchActive: false,
            nextSwitchAllowedAt: nil, activeSwitchDays: 30
        )
        let store = EntitlementStore(api: api)
        await store.refresh()
        return store
    }

    private static let layan = Child(id: "c1", number: 1001, parentId: "p", name: "ليان", age: 7,
                                     avatar: .rabbit, level: .beginner, points: 447, streakDays: 5)

    private func parentView(free: Bool) -> ParentProgressView {
        ParentProgressView(
            child: Self.layan,
            progress: DashboardFixtures.decode(ChildProgress.self, DashboardFixtures.progress(locked: free)),
            insights: free ? nil : DashboardFixtures.decode(ChildInsights.self, DashboardFixtures.insights),
            weeklyReport: free ? .idle : .loaded(DashboardFixtures.decode(WeeklyReport.self, DashboardFixtures.report))
        )
    }

    func test17FreeParentDashboard() async throws {
        let e = await entitlements(paused: true)
        try await shootPages("17-free-parent-dashboard", app(parentView(free: true), e))
    }

    func test18FreeChildDashboard() async throws {
        let e = await entitlements(paused: true)
        let view = DashboardView(api: DashboardServer.api(free: true), child: Self.layan) {}
        try await shootPages("18-free-child-dashboard", app(view, e))
    }

    func test19PlusParentDashboard() async throws {
        let e = await plusEntitlements()
        try await shootPages("19-plus-parent-dashboard", app(parentView(free: false), e))
    }

    func test20PlusChildDashboard() async throws {
        let e = await plusEntitlements()
        let view = DashboardView(api: DashboardServer.api(free: false), child: Self.layan) {}
        try await shootPages("20-plus-child-dashboard", app(view, e))
    }

    // MARK: Building a screen

    private func flow(
        _ scenario: Scenario,
        start: SubscriptionRoute? = nil,
        period: String = "monthly",
        pricesAvailable: Bool = true
    ) -> some View {
        let store = StoreService()
        if pricesAvailable {
            store.offers = Self.offers
            store.productsState = .loaded
            store.isEligibleForIntroOffer = scenario.isFree
        } else {
            store.productsState = .unavailable("الأسعار غير متاحة الآن. تحقق من الاتصال وحاول مرة أخرى")
        }
        return SubscriptionFlowView(api: ScreenshotAPI(scenario), store: store, start: start, period: period)
    }

    /// Prices as the App Store formats them for a Saudi storefront. Test values.
    private static let offers: [String: StoreOffer] = [
        "com.anees.plus.monthly": StoreOffer(productId: "com.anees.plus.monthly", displayPrice: "19.99 ر.س", period: "monthly", freeTrialDays: 7),
        "com.anees.plus.annual": StoreOffer(productId: "com.anees.plus.annual", displayPrice: "189.99 ر.س", period: "annual", freeTrialDays: 7),
        "com.anees.family.monthly": StoreOffer(productId: "com.anees.family.monthly", displayPrice: "29.99 ر.س", period: "monthly", freeTrialDays: 7),
        "com.anees.family.annual": StoreOffer(productId: "com.anees.family.annual", displayPrice: "279.99 ر.س", period: "annual", freeTrialDays: 7),
    ]

    // MARK: Rendering

    /// A long screen as successive screen-sized pages, scrolled the way a
    /// parent would. (One very tall window exceeds the GPU's texture size —
    /// about 8192 pixels — and renders blank at 3x.) Pages overlap a little so
    /// nothing falls between two of them.
    private func shootPages(_ name: String, _ view: some View) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.screen.bounds
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        try await Task.sleep(for: .seconds(1.5))

        let scroll = try XCTUnwrap(Self.scrollViews(in: window).max { $0.contentSize.height < $1.contentSize.height })
        let maxOffset = max(0, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
        let step = max(scroll.bounds.height - 90, 200)
        let device = UIDevice.current.name.replacingOccurrences(of: " ", with: "-")

        var page = 1
        var offset: CGFloat = 0
        while true {
            scroll.setContentOffset(CGPoint(x: 0, y: offset - scroll.adjustedContentInset.top), animated: false)
            try await Task.sleep(for: .seconds(0.4))
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            try XCTUnwrap(image.pngData()).write(to: folder.appendingPathComponent("\(device)-\(name)-p\(page).png"))
            if offset >= maxOffset || page >= 8 { break }
            offset = min(offset + step, maxOffset)
            page += 1
        }
        window.isHidden = true
    }

    private static func scrollViews(in view: UIView) -> [UIScrollView] {
        var found: [UIScrollView] = []
        if let scroll = view as? UIScrollView { found.append(scroll) }
        return found + view.subviews.flatMap { scrollViews(in: $0) }
    }

    private func shoot(_ name: String, _ view: some View, fullPage: Bool = false, height: CGFloat = 2600) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let screen = scene.screen.bounds
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: screen.width, height: fullPage ? height : screen.height)
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()

        try await Task.sleep(for: .seconds(1.5))

        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true

        let device = UIDevice.current.name.replacingOccurrences(of: " ", with: "-")
        let file = folder.appendingPathComponent("\(device)-\(name).png")
        try XCTUnwrap(image.pngData()).write(to: file)
    }
}

// MARK: - The server, for screenshots

private enum Scenario {
    case plusFamily, freeTwoChildren, freeTooSoon, loading, failing

    var isFree: Bool { self != .plusFamily }
}

private final class ScreenshotAPI: SubscriptionAPI, @unchecked Sendable {
    private let scenario: Scenario
    init(_ scenario: Scenario) { self.scenario = scenario }

    private func gate() async throws {
        switch scenario {
        case .loading: try await Task.sleep(for: .seconds(3600))
        case .failing: throw APIError.server(status: 503, code: nil, message: nil)
        default: break
        }
    }

    func plans() async throws -> PlansCatalogue {
        try await gate()
        return .sample
    }

    func subscription() async throws -> SubscriptionState {
        try await gate()
        let now = Date()
        switch scenario {
        case .plusFamily:
            return SubscriptionState(
                plan: "plus", displayName: "أنيس بلس", status: "active",
                productId: "com.anees.plus.monthly", period: "monthly", isTrial: false,
                expiresAt: now.addingTimeInterval(16 * 86_400), graceUntil: nil, autoRenew: true,
                renewsToPlan: nil, maxActiveChildren: 2,
                children: [
                    ChildPlanState(id: "c1", name: "ليان", childNumber: 1001, active: true, pausedReason: nil),
                    ChildPlanState(id: "c2", name: "يوسف", childNumber: 1002, active: true, pausedReason: nil),
                ],
                activeCount: 2, choiceNeeded: false, canSwitchActive: false,
                nextSwitchAllowedAt: nil, activeSwitchDays: 30
            )
        default:
            let tooSoon = scenario == .freeTooSoon
            return SubscriptionState(
                plan: "free", displayName: "المجانية", status: "none",
                productId: nil, period: nil, isTrial: false, expiresAt: nil, graceUntil: nil,
                autoRenew: nil, renewsToPlan: nil, maxActiveChildren: 1,
                children: [
                    ChildPlanState(id: "c1", name: "ليان", childNumber: 1001, active: true, pausedReason: nil),
                    ChildPlanState(id: "c2", name: "يوسف", childNumber: 1002, active: false, pausedReason: tooSoon ? "parent_choice" : "plan_change"),
                ],
                activeCount: 1, choiceNeeded: true, canSwitchActive: !tooSoon,
                nextSwitchAllowedAt: tooSoon ? now.addingTimeInterval(21 * 86_400) : nil,
                activeSwitchDays: 30
            )
        }
    }

    func credits() async throws -> CreditsState {
        try await gate()
        if scenario == .plusFamily {
            return CreditsState(balance: 362, usable: true, plan: "plus", monthlyCredits: 400,
                                periodStart: Date().addingTimeInterval(-14 * 86_400),
                                periodEnd: Date().addingTimeInterval(16 * 86_400))
        }
        return CreditsState(balance: 0, usable: false, plan: "free", monthlyCredits: 0, periodStart: nil, periodEnd: nil)
    }

    func creditHistory(beforeId: Int?, limit: Int) async throws -> CreditHistoryPage {
        try await gate()
        guard scenario == .plusFamily else { return CreditHistoryPage(items: [], nextBeforeId: nil) }
        let day: TimeInterval = 86_400
        let now = Date()
        return CreditHistoryPage(items: [
            CreditHistoryItem(id: 9, kind: "spend", title: "تأليف قصة", childName: "ليان", amount: -10, pending: true, createdAt: now),
            CreditHistoryItem(id: 8, kind: "spend", title: "تقييم الخط", childName: "يوسف", amount: -3, pending: false, createdAt: now.addingTimeInterval(-day)),
            CreditHistoryItem(id: 7, kind: "spend", title: "نص قراءة جديد", childName: "ليان", amount: -5, pending: false, createdAt: now.addingTimeInterval(-2 * day)),
            CreditHistoryItem(id: 6, kind: "spend", title: "تصحيح الكتابة", childName: "يوسف", amount: -2, pending: false, createdAt: now.addingTimeInterval(-3 * day)),
            CreditHistoryItem(id: 5, kind: "spend", title: "تحليل النطق", childName: "ليان", amount: -2, pending: false, createdAt: now.addingTimeInterval(-5 * day)),
            CreditHistoryItem(id: 2, kind: "grant", title: "رصيد الشهر", childName: nil, amount: 400, pending: false, createdAt: now.addingTimeInterval(-14 * day)),
            CreditHistoryItem(id: 1, kind: "expire", title: "انتهاء رصيد الفترة السابقة", childName: nil, amount: -16, pending: false, createdAt: now.addingTimeInterval(-14 * day)),
        ], nextBeforeId: nil)
    }

    func setActiveChildren(_ childIds: [String]) async throws -> SubscriptionState {
        try await subscription()
    }
}
