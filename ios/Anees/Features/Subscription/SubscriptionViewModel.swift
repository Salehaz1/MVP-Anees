import Foundation

/// The subscription endpoints, as the screens use them. `AneesAPI` in the app;
/// a double in tests.
protocol SubscriptionAPI: Sendable {
    func plans() async throws -> PlansCatalogue
    func subscription() async throws -> SubscriptionState
    func credits() async throws -> CreditsState
    func creditHistory(beforeId: Int?, limit: Int) async throws -> CreditHistoryPage
    func setActiveChildren(_ childIds: [String]) async throws -> SubscriptionState
}

extension AneesAPI: SubscriptionAPI {}

/// One model for every subscription screen in a presentation, so a purchase
/// on the plans screen is reflected on the overview the parent returns to.
///
/// Plans, limits, credits and what the family has all come from the server.
/// StoreKit supplies only prices and trial eligibility. After a purchase or a
/// restore the model asks the server again rather than trusting the device.
@MainActor
final class SubscriptionViewModel: ObservableObject {

    struct Notice: Equatable {
        enum Kind { case success, info, error }
        let kind: Kind
        let message: String
    }

    @Published private(set) var catalogue: ActivityState<PlansCatalogue> = .idle
    @Published private(set) var state: ActivityState<SubscriptionState> = .idle
    @Published private(set) var credits: ActivityState<CreditsState> = .idle

    @Published private(set) var history: [CreditHistoryItem] = []
    @Published private(set) var historyState: ActivityState<Void> = .idle
    @Published private(set) var nextBeforeId: Int?
    @Published private(set) var isLoadingMoreHistory = false

    @Published var selectedPeriod = "monthly"
    @Published var notice: Notice?
    @Published private(set) var isRestoring = false
    @Published private(set) var isSavingChildren = false

    let store: StoreService
    private let api: SubscriptionAPI

    init(api: SubscriptionAPI, store: StoreService) {
        self.api = api
        self.store = store
    }

    // MARK: - Loading

    /// The plan, the children and the credits, together; then prices for the
    /// products the server lists.
    func loadOverview() async {
        if state.value == nil { state = .loading }
        if catalogue.value == nil { catalogue = .loading }
        if credits.value == nil { credits = .loading }

        async let plans = result { try await self.api.plans() }
        async let subscription = result { try await self.api.subscription() }
        async let balance = result { try await self.api.credits() }

        catalogue = await plans
        state = await subscription
        credits = await balance

        if let ids = catalogue.value?.productIds, store.productsState != .loaded {
            await store.loadProducts(ids)
        }
    }

    func refreshAfterChange() async {
        async let subscription = result { try await self.api.subscription() }
        async let balance = result { try await self.api.credits() }
        state = await subscription
        credits = await balance
    }

    func loadHistory() async {
        historyState = .loading
        do {
            let page = try await api.creditHistory(beforeId: nil, limit: 30)
            history = page.items
            nextBeforeId = page.nextBeforeId
            historyState = .loaded(())
        } catch {
            historyState = .failed(ActivityFailure(error))
        }
    }

    func loadMoreHistory() async {
        guard let before = nextBeforeId, !isLoadingMoreHistory else { return }
        isLoadingMoreHistory = true
        defer { isLoadingMoreHistory = false }
        if let page = try? await api.creditHistory(beforeId: before, limit: 30) {
            history += page.items
            nextBeforeId = page.nextBeforeId
        }
    }

    // MARK: - Purchase and restore

    func purchase(productId: String) async {
        guard let product = store.products[productId] else {
            notice = Notice(kind: .error, message: "هذه الخطة غير متاحة للشراء الآن")
            return
        }
        switch await store.purchase(product) {
        case .purchased(let newState):
            state = .loaded(newState)
            await refreshAfterChange()
            notice = Notice(kind: .success, message: "تم الاشتراك في \(newState.displayName). شكرًا لك!")
        case .pending:
            notice = Notice(kind: .info, message: "الشراء بانتظار الموافقة. سيُفعَّل الاشتراك تلقائيًا بعدها")
        case .cancelled:
            break
        case .failed(let message):
            notice = Notice(kind: .error, message: message)
        }
    }

    func restore() async {
        isRestoring = true
        defer { isRestoring = false }
        switch await store.restore() {
        case .restored(let newState):
            state = .loaded(newState)
            await refreshAfterChange()
            notice = Notice(kind: .success, message: "تمت استعادة اشتراكك")
        case .nothingToRestore:
            notice = Notice(kind: .info, message: "لا يوجد اشتراك سابق لاستعادته في حساب Apple هذا")
        case .failed(let message):
            notice = Notice(kind: .error, message: message)
        }
    }

    // MARK: - Active children

    func saveActiveChildren(_ ids: [String]) async -> Bool {
        isSavingChildren = true
        defer { isSavingChildren = false }
        do {
            state = .loaded(try await api.setActiveChildren(ids))
            notice = Notice(kind: .success, message: "تم حفظ اختيارك")
            return true
        } catch {
            notice = Notice(kind: .error, message: ActivityFailure(error).message)
            return false
        }
    }

    // MARK: - Helpers

    private func result<Value>(_ work: @escaping () async throws -> Value) async -> ActivityState<Value> {
        do {
            return .loaded(try await work())
        } catch {
            return .failed(ActivityFailure(error))
        }
    }

    /// The plan the family is on, from the catalogue.
    var currentPlan: PlanInfo? {
        guard let plan = state.value?.plan else { return nil }
        return catalogue.value?.plans.first { $0.plan == plan }
    }

    /// The App Store's offer for one plan in the selected period, if StoreKit
    /// returned it.
    func offer(for plan: PlanInfo) -> StoreOffer? {
        guard let info = plan.products.first(where: { $0.period == selectedPeriod }) else { return nil }
        return store.offers[info.productId]
    }

    func productInfo(for plan: PlanInfo) -> ProductInfo? {
        plan.products.first { $0.period == selectedPeriod }
    }
}
