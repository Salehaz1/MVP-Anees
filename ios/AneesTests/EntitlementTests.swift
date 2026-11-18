import XCTest
@testable import Anees

@MainActor
final class EntitlementStoreTests: XCTestCase {

    private func store(plan: String, children: [ChildPlanState]) async -> EntitlementStore {
        let api = FakeSubscriptionAPI()
        api.state = .sample(plan: plan, status: plan == "free" ? "none" : "active", children: children)
        let store = EntitlementStore(api: api)
        await store.refresh()
        return store
    }

    private let active = ChildPlanState(id: "c1", name: "ليان", childNumber: 1001, active: true, pausedReason: nil)
    private let paused = ChildPlanState(id: "c2", name: "يوسف", childNumber: 1002, active: false, pausedReason: "plan_change")

    func testFreeLocksWhatTheServerSaysItDoesNotInclude() async {
        let store = await store(plan: "free", children: [active])
        XCTAssertEqual(store.availability(of: .reading, childId: "c1"), .available)
        XCTAssertEqual(store.availability(of: .game, childId: "c1"), .available)
        XCTAssertEqual(store.availability(of: .story, childId: "c1"), .locked(planName: "أنيس بلس"),
                       "the plan that unlocks it is named from /plans, not from Swift")
        XCTAssertEqual(store.lockedModules(for: "c1"),
                       [.writing, .pronunciation, .handwriting, .story])
    }

    func testPlusLocksNothing() async {
        let store = await store(plan: "plus", children: [active])
        XCTAssertTrue(store.lockedModules(for: "c1").isEmpty)
    }

    func testAPausedChildIsPausedEverywhereEvenOnPlus() async {
        let store = await store(plan: "plus", children: [active, paused])
        XCTAssertEqual(store.availability(of: .reading, childId: "c2"), .paused)
        XCTAssertEqual(store.availability(of: .reading, childId: "c1"), .available)
        XCTAssertEqual(EntitlementStore.Availability.paused.childMessage, "اطلب من وليّ أمرك تفعيل حسابك")
    }

    func testBeforeTheServerAnswersNothingIsLocked() {
        let store = EntitlementStore(api: FakeSubscriptionAPI())
        XCTAssertEqual(store.availability(of: .story, childId: "c1"), .available,
                       "unknown is not locked; the server still refuses what is not allowed")
        XCTAssertFalse(store.newChildWillBePaused)
    }

    func testANewChildAtTheLimitWillBePaused() async {
        let full = await store(plan: "free", children: [active])
        XCTAssertTrue(full.newChildWillBePaused)
        XCTAssertEqual(full.maxActiveChildren, 1)
        let room = await store(plan: "plus", children: [active])
        XCTAssertFalse(room.newChildWillBePaused)
    }

    func testTheLockedLineNamesThePlanAndNoPrice() {
        let message = EntitlementStore.Availability.locked(planName: "أنيس بلس").childMessage
        XCTAssertEqual(message, "هذا النشاط متاح في أنيس بلس. اطلب من وليّ أمرك.")
    }
}

final class AccessBlockTests: XCTestCase {

    func testEveryCodeBecomesAChildSafeBlock() {
        let cases: [(String, String?, AccessBlock)] = [
            ("feature_locked", "هذا النشاط متاح في أنيس بلس. اطلب من وليّ أمرك.",
             .featureLocked("هذا النشاط متاح في أنيس بلس. اطلب من وليّ أمرك.")),
            ("insufficient_credits", "رصيدك 0 والتكلفة 2", .needsParent),
            ("child_paused", nil, .childPaused),
            ("free_quota_reached", "استُخدمت 3 فقرات في آخر 7 أيام.", .quotaReached("استُخدمت 3 فقرات في آخر 7 أيام.")),
            ("child_limit_reached", nil, .childLimitReached("وصلت إلى الحد الأقصى للأطفال النشطين في خطتك")),
        ]
        for (code, message, expected) in cases {
            XCTAssertEqual(AccessBlock(code: code, serverMessage: message), expected, code)
        }
        XCTAssertNil(AccessBlock(code: "ai_unavailable", serverMessage: nil))
    }

    func testChildrenNeverReadAboutCreditsOrPrices() {
        let blocks: [AccessBlock] = [
            AccessBlock(code: "insufficient_credits", serverMessage: "رصيدك 0 والتكلفة 2 وحدة")!,
            .childPaused, .needsParent,
            .featureLocked(AccessBlock.lockedFallback),
        ]
        for block in blocks {
            for word in ["رصيد", "وحدة", "سعر", "ر.س", "اشترِ", "اشترك"] {
                XCTAssertFalse(block.message.contains(word), "\(block): \(word)")
            }
        }
        XCTAssertEqual(AccessBlock.needsParent.message, "أنيس يحتاج مساعدة وليّ أمرك")
    }

    func testABlockIsNotOfferedARetry() {
        let failure = ActivityFailure(APIError.server(status: 403, code: "child_paused", message: "x"))
        XCTAssertEqual(failure.block, .childPaused)
        XCTAssertFalse(failure.canRetry)
        XCTAssertEqual(failure.message, "اطلب من وليّ أمرك تفعيل حسابك")
    }

    func testEachBlockSendsTheParentToTheRightScreen() {
        XCTAssertEqual(AccessBlock.childPaused.parentDestination, .activeChildren)
        XCTAssertEqual(AccessBlock.featureLocked("x").parentDestination, .plans)
        XCTAssertEqual(AccessBlock.needsParent.parentDestination, .credits)
    }
}
