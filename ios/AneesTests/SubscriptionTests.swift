import StoreKit
import StoreKitTest
import XCTest
@testable import Anees

// MARK: - Doubles (test target only)

/// The server's side of a purchase: records what it was sent, answers as told.
final class FakeVerifier: PurchaseVerifying, @unchecked Sendable {
    enum Answer { case accept, offline, refuse(Int) }

    var answer: Answer = .accept
    private(set) var received: [(transaction: String, renewal: String?)] = []

    func verifyPurchase(signedTransaction: String, signedRenewalInfo: String?) async throws -> SubscriptionState {
        received.append((signedTransaction, signedRenewalInfo))
        switch answer {
        case .accept:
            return .sample(plan: "plus", status: "active")
        case .offline:
            throw APIError.offline
        case .refuse(let status):
            throw APIError.server(
                status: status, code: "subscription_linked_to_other_account",
                message: "هذا الاشتراك مرتبط بحساب آخر في أنيس: s***@a***.test"
            )
        }
    }
}

final class FakeSubscriptionAPI: SubscriptionAPI, @unchecked Sendable {
    var state = SubscriptionState.sample(plan: "free", status: "none")
    var catalogue = PlansCatalogue.sample
    var savedChildren: [String]?

    func plans() async throws -> PlansCatalogue { catalogue }
    func subscription() async throws -> SubscriptionState { state }
    func credits() async throws -> CreditsState {
        CreditsState(balance: state.isFree ? 0 : 400, usable: !state.isFree, plan: state.plan,
                     monthlyCredits: state.isFree ? 0 : 400, periodStart: nil, periodEnd: nil)
    }
    func creditHistory(beforeId: Int?, limit: Int) async throws -> CreditHistoryPage {
        CreditHistoryPage(items: [], nextBeforeId: nil)
    }
    func setActiveChildren(_ childIds: [String]) async throws -> SubscriptionState {
        savedChildren = childIds
        return state
    }
}

extension SubscriptionState {
    static func sample(plan: String, status: String, children: [ChildPlanState] = []) -> SubscriptionState {
        SubscriptionState(
            plan: plan, displayName: plan == "free" ? "المجانية" : "أنيس بلس", status: status,
            productId: plan == "free" ? nil : "com.anees.plus.monthly", period: plan == "free" ? nil : "monthly",
            isTrial: false, expiresAt: nil, graceUntil: nil, autoRenew: true, renewsToPlan: nil,
            maxActiveChildren: plan == "free" ? 1 : 2, children: children,
            activeCount: children.filter(\.active).count, choiceNeeded: false,
            canSwitchActive: false, nextSwitchAllowedAt: nil, activeSwitchDays: 30
        )
    }
}

extension PlansCatalogue {
    static let sample = PlansCatalogue(
        plans: [
            PlanInfo(plan: "free", rank: 0, displayName: "المجانية", maxActiveChildren: 1,
                     monthlyCredits: 0, trialCredits: 0, features: ["reading_companion", "word_game"],
                     quotas: [QuotaInfo(operation: "reading_passage", scope: "account", windowDays: 7, allowance: 3),
                              QuotaInfo(operation: "word_game_round", scope: "child", windowDays: 1, allowance: 3)],
                     products: []),
            PlanInfo(plan: "plus", rank: 1, displayName: "أنيس بلس", maxActiveChildren: 2,
                     monthlyCredits: 400, trialCredits: 80, features: SubscriptionCopy.featureOrder, quotas: [],
                     products: [ProductInfo(productId: "com.anees.plus.monthly", period: "monthly"),
                                ProductInfo(productId: "com.anees.plus.annual", period: "annual")]),
            PlanInfo(plan: "family", rank: 2, displayName: "أنيس العائلة", maxActiveChildren: 4,
                     monthlyCredits: 800, trialCredits: 160, features: SubscriptionCopy.featureOrder, quotas: [],
                     products: [ProductInfo(productId: "com.anees.family.monthly", period: "monthly"),
                                ProductInfo(productId: "com.anees.family.annual", period: "annual")]),
        ],
        creditCosts: [CreditCost(operation: "story_generation", cost: 10, label: "تأليف قصة")]
    )
}

// MARK: - Wording

final class SubscriptionCopyTests: XCTestCase {

    func testChildrenLimitFollowsArabicCounting() {
        XCTAssertEqual(SubscriptionCopy.childrenLimit(1), "طفل واحد")
        XCTAssertEqual(SubscriptionCopy.childrenLimit(2), "طفلان")
        XCTAssertEqual(SubscriptionCopy.childrenLimit(4), "حتى 4 أطفال")
        XCTAssertEqual(SubscriptionCopy.childrenLimit(12), "حتى 12 طفلًا")
    }

    func testQuotasSayRollingWindowNeverPerWeek() {
        let reading = QuotaInfo(operation: "reading_passage", scope: "account", windowDays: 7, allowance: 3)
        let game = QuotaInfo(operation: "word_game_round", scope: "child", windowDays: 1, allowance: 3)
        XCTAssertEqual(SubscriptionCopy.quota(reading), "3 فقرات في آخر 7 أيام")
        XCTAssertEqual(SubscriptionCopy.quota(game), "3 جولات لكل طفل في آخر 24 ساعة")
        for text in [SubscriptionCopy.quota(reading), SubscriptionCopy.quota(game)] {
            XCTAssertFalse(text.contains("أسبوع"))
            XCTAssertFalse(text.contains("يوميًا"))
        }
        let one = QuotaInfo(operation: "reading_passage", scope: "account", windowDays: 2, allowance: 1)
        XCTAssertEqual(SubscriptionCopy.quota(one), "فقرة واحدة في آخر يومين")
    }

    /// scripts/fixtures/quota-wording.json — the same list the backend's
    /// test_wording.py checks the server against. One wording, two codebases.
    func testQuotaWordingMatchesTheServersFixture() throws {
        struct Fixture: Decodable {
            struct Case: Decodable {
                let operation: String
                let scope: String
                let windowDays: Int
                let allowance: Int
                let text: String
            }
            let cases: [Case]
        }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "quota-wording", withExtension: "json"))
        let fixture = try JSONDecoder.api.decode(Fixture.self, from: Data(contentsOf: url))
        XCTAssertGreaterThan(fixture.cases.count, 5)
        for item in fixture.cases {
            let quota = QuotaInfo(operation: item.operation, scope: item.scope,
                                  windowDays: item.windowDays, allowance: item.allowance)
            XCTAssertEqual(SubscriptionCopy.quota(quota), item.text)
        }
    }

    func testPriceAlwaysCarriesItsPeriod() {
        XCTAssertTrue(SubscriptionCopy.price("19.99 ر.س", period: "monthly").hasSuffix("شهريًا"))
        XCTAssertTrue(SubscriptionCopy.price("189.99 ر.س", period: "annual").hasSuffix("سنويًا"))
    }

    func testTrialLineNamesTheBilledPriceAfterIt() {
        let line = SubscriptionCopy.trial(days: 7, displayPrice: "19.99 ر.س", period: "monthly")
        XCTAssertTrue(line.hasPrefix("7 أيام مجانًا، ثم"))
        XCTAssertTrue(line.contains("19.99 ر.س"))
        XCTAssertTrue(line.hasSuffix("شهريًا"))
    }

    func testCredits() {
        XCTAssertEqual(SubscriptionCopy.credits(1), "وحدة واحدة")
        XCTAssertEqual(SubscriptionCopy.credits(2), "وحدتان")
        XCTAssertEqual(SubscriptionCopy.credits(10), "10 وحدات")
        XCTAssertEqual(SubscriptionCopy.credits(80), "80 وحدةً")
        XCTAssertEqual(SubscriptionCopy.credits(400), "400 وحدة")
        XCTAssertEqual(SubscriptionCopy.creditsNoun(400), "وحدة")
        XCTAssertEqual(SubscriptionCopy.creditsNoun(5), "وحدات")
    }

    func testAutoRenewTermsCoverWhatAppleRequires() {
        let terms = SubscriptionCopy.autoRenewTerms
        XCTAssertTrue(terms.contains("يتجدد الاشتراك تلقائيًا"))
        XCTAssertTrue(terms.contains("24 ساعة"))
        XCTAssertTrue(terms.contains("إلغاؤه"))
    }

    func testStateDecodesFromTheServer() throws {
        let json = """
        {"plan":"plus","display_name":"أنيس بلس","status":"active","product_id":"com.anees.plus.monthly",
         "period":"monthly","is_trial":false,"expires_at":"2026-12-18T09:00:00.123456+00:00",
         "grace_until":null,"auto_renew":true,"renews_to_plan":null,"max_active_children":2,
         "children":[{"id":"c1","name":"ليان","child_number":1001,"active":true,"paused_reason":null}],
         "active_count":1,"choice_needed":false,"can_switch_active":false,
         "next_switch_allowed_at":null,"active_switch_days":30}
        """
        let state = try JSONDecoder.api.decode(SubscriptionState.self, from: Data(json.utf8))
        XCTAssertEqual(state.maxActiveChildren, 2)
        XCTAssertNotNil(state.expiresAt, "microsecond timestamps from Postgres must decode")
        XCTAssertEqual(SubscriptionCopy.activeChildren(state), "1 من 2".bidiIsolated)
    }
}

// MARK: - StoreKit, against the local test configuration

@MainActor
final class StoreServiceTests: XCTestCase {

    private var session: SKTestSession!
    private var verifier: FakeVerifier!
    private var store: StoreService!
    private let parentId = UUID()

    private static let ids = PlansCatalogue.sample.productIds

    override func setUp() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Anees", withExtension: "storekit"))
        session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        verifier = FakeVerifier()
        store = StoreService()
        let token = parentId
        store.start(backend: verifier) { token }
    }

    override func tearDown() async throws {
        session.clearTransactions()
    }

    /// StoreKit's local test environment serves products only to an app
    /// installed for development — signed with an Apple Development identity.
    /// On a Mac with no Apple ID in Xcode it serves nothing, and these tests
    /// say so instead of failing or faking a purchase.
    private func loadProductsOrSkip() async throws {
        await store.loadProducts(Self.ids)
        guard store.productsState == .loaded else {
            throw XCTSkip("""
            StoreKit's test environment served no products: the app is not \
            signed for development. Sign in to Xcode with an Apple ID \
            (Settings → Accounts) and run again.
            """)
        }
    }

    func testProductsAndTrialEligibilityComeFromTheStore() async throws {
        try await loadProductsOrSkip()
        XCTAssertEqual(Set(store.products.keys), Set(Self.ids))
        let offer = try XCTUnwrap(store.offers["com.anees.plus.monthly"])
        XCTAssertFalse(offer.displayPrice.isEmpty)
        XCTAssertEqual(offer.period, "monthly")
        XCTAssertEqual(offer.freeTrialDays, 7)
        XCTAssertEqual(store.offers["com.anees.family.annual"]?.period, "annual")
        XCTAssertTrue(store.isEligibleForIntroOffer, "a new Apple account may take the trial")
    }

    func testAPurchaseIsSentWithTheParentsTokenAndFinishedAfterTheServerConfirms() async throws {
        try await loadProductsOrSkip()
        let product = try XCTUnwrap(store.products["com.anees.plus.monthly"])

        let outcome = await store.purchase(product)

        guard case .purchased(let state) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(state.plan, "plus", "the entitlement is the server's answer")
        XCTAssertEqual(verifier.received.count, 1)
        let payload = try Self.payload(of: verifier.received[0].transaction)
        XCTAssertEqual(payload["appAccountToken"] as? String, parentId.uuidString.lowercased())
        XCTAssertEqual(payload["productId"] as? String, "com.anees.plus.monthly")
        let unfinished = await Self.unfinishedCount()
        XCTAssertEqual(unfinished, 0, "finished once the server confirmed")
    }

    func testWhenTheServerIsUnreachableTheTransactionStaysUnfinished() async throws {
        verifier.answer = .offline
        try await loadProductsOrSkip()
        let outcome = await store.purchase(try XCTUnwrap(store.products["com.anees.family.monthly"]))

        guard case .failed = outcome else { return XCTFail("\(outcome)") }
        let unfinished = await Self.unfinishedCount()
        XCTAssertEqual(unfinished, 1, "StoreKit will hand it back; nothing is lost")

        // The server is back: the retry path finishes it.
        verifier.answer = .accept
        await store.processUnfinished()
        let after = await Self.unfinishedCount()
        XCTAssertEqual(after, 0)
    }

    func testADefiniteRefusalIsShownAndNotRetriedForever() async throws {
        verifier.answer = .refuse(409)
        try await loadProductsOrSkip()
        let outcome = await store.purchase(try XCTUnwrap(store.products["com.anees.plus.annual"]))

        guard case .failed(let message) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertTrue(message.contains("s***@a***.test"), "the other account, masked")
        let unfinished = await Self.unfinishedCount()
        XCTAssertEqual(unfinished, 0)
    }

    func testAskToBuyIsPendingAndUnlocksNothing() async throws {
        session.askToBuyEnabled = true
        try await loadProductsOrSkip()
        let outcome = await store.purchase(try XCTUnwrap(store.products["com.anees.plus.monthly"]))

        XCTAssertEqual(outcome, .pending)
        XCTAssertTrue(verifier.received.isEmpty, "nothing is sent until a parent approves")
    }

    func testRestoreSendsTheCurrentSubscription() async throws {
        try await loadProductsOrSkip()
        _ = await store.purchase(try XCTUnwrap(store.products["com.anees.plus.monthly"]))
        let before = verifier.received.count

        let outcome = await store.restore(syncWithAppStore: false)

        guard case .restored = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(verifier.received.count, before + 1)
    }

    func testNothingToRestore() async {
        let outcome = await store.restore(syncWithAppStore: false)
        XCTAssertEqual(outcome, .nothingToRestore)
    }

    // MARK: Helpers

    static func payload(of jws: String) throws -> [String: Any] {
        var part = String(jws.split(separator: ".")[1])
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while part.count % 4 != 0 { part += "=" }
        let data = try XCTUnwrap(Data(base64Encoded: part))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    static func unfinishedCount() async -> Int {
        var count = 0
        for await _ in Transaction.unfinished { count += 1 }
        return count
    }
}

// MARK: - The model

@MainActor
final class SubscriptionViewModelTests: XCTestCase {

    func testThePlanAfterAPurchaseIsTheServersNotTheDevices() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Anees", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        defer { session.clearTransactions() }

        let api = FakeSubscriptionAPI()
        let verifier = FakeVerifier()
        let store = StoreService()
        store.start(backend: verifier) { UUID() }
        let model = SubscriptionViewModel(api: api, store: store)

        await model.loadOverview()
        XCTAssertEqual(model.state.value?.plan, "free")
        guard store.productsState == .loaded else {
            throw XCTSkip("StoreKit's test environment served no products: sign in to Xcode with an Apple ID and run again.")
        }

        api.state = .sample(plan: "plus", status: "active")
        await model.purchase(productId: "com.anees.plus.monthly")

        XCTAssertEqual(model.state.value?.plan, "plus")
        XCTAssertEqual(model.credits.value?.balance, 400, "refreshed from the server after the purchase")
        XCTAssertEqual(model.notice?.kind, .success)
    }

    func testEverythingButThePriceComesFromTheServer() async {
        let api = FakeSubscriptionAPI()
        api.state = .sample(plan: "plus", status: "active")
        let model = SubscriptionViewModel(api: api, store: StoreService())

        await model.loadOverview()

        XCTAssertEqual(model.state.value?.maxActiveChildren, 2)
        XCTAssertEqual(model.credits.value?.balance, 400)
        XCTAssertEqual(model.currentPlan?.displayName, "أنيس بلس")
        XCTAssertEqual(model.catalogue.value?.productIds.count, 4)
        // With no offer from the App Store there is no price and no buy
        // button — never a price of the app's own.
        XCTAssertNil(model.offer(for: model.catalogue.value!.plans[1]))
    }

    func testAnUnknownProductIsNotOffered() async {
        let model = SubscriptionViewModel(api: FakeSubscriptionAPI(), store: StoreService())
        await model.purchase(productId: "com.anees.nothing")
        XCTAssertEqual(model.notice?.kind, .error)
    }
}
