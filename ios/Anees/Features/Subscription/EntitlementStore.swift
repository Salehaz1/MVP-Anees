import SwiftUI

/// What the family's plan allows, for the screens to ask.
///
/// Fed by `GET /subscription` and `GET /plans`: the plan, its features, the
/// active-children limit and which children are paused all come from the
/// server, and no limit is written in Swift. Owned by `AppSession` and
/// refreshed on sign-in, after a child is added, and when the parent closes
/// the subscription screens.
///
/// It decides what the app *shows* — a lock badge, the locked screen, the
/// "this child will be paused" notice. The server decides what *happens*: every
/// request is checked again there, so a stale answer here can at worst show a
/// screen the server then refuses, never unlock anything.
@MainActor
final class EntitlementStore: ObservableObject {

    enum Availability: Equatable {
        case available
        /// The plan does not include it. The name is the cheapest plan that
        /// does, from configuration.
        case locked(planName: String)
        /// The child is above the plan's active-children limit.
        case paused
    }

    @Published private(set) var subscription: SubscriptionState?
    @Published private(set) var catalogue: PlansCatalogue?
    /// The family's shared balance, for the parent dashboard.
    @Published private(set) var credits: CreditsState?

    private let api: SubscriptionAPI

    init(api: SubscriptionAPI) {
        self.api = api
    }

    /// Both reads together. A failure keeps what was known: an offline
    /// moment must not lock a child out of everything.
    func refresh() async {
        async let state = try? api.subscription()
        async let plans = try? api.plans()
        async let balance = try? api.credits()
        if let state = await state { subscription = state }
        if let plans = await plans { catalogue = plans }
        if let balance = await balance { credits = balance }
    }

    func clear() {
        subscription = nil
        catalogue = nil
        credits = nil
    }

    // MARK: - Questions

    func availability(of module: LearningModule, childId: String) -> Availability {
        guard let feature = module.featureKey else { return .available }
        guard let subscription, let catalogue else { return .available }   // not known yet: the server decides
        if !isChildActive(childId) { return .paused }
        guard let plan = catalogue.plans.first(where: { $0.plan == subscription.plan }),
              !plan.includes(feature) else { return .available }
        return .locked(planName: cheapestPlan(with: feature)?.displayName ?? "")
    }

    /// Unknown children (not in the server's list yet) count as active.
    func isChildActive(_ childId: String) -> Bool {
        subscription?.children.first { $0.id == childId }?.active ?? true
    }

    /// Modules the orbit draws with a lock, for one child.
    func lockedModules(for childId: String) -> Set<LearningModule> {
        Set(LearningModule.allCases.filter { availability(of: $0, childId: childId) != .available })
    }

    /// Adding a child now would create them paused: every slot is taken.
    var newChildWillBePaused: Bool {
        guard let subscription else { return false }
        return subscription.activeCount >= subscription.maxActiveChildren
    }

    var maxActiveChildren: Int? { subscription?.maxActiveChildren }

    func cheapestPlan(with feature: String) -> PlanInfo? {
        catalogue?.plans.sorted { $0.rank < $1.rank }.first { $0.includes(feature) }
    }
}

extension LearningModule {
    /// The `feature_configurations` row that gates this activity. Mini-games,
    /// the library and achievements are free for everyone and have none.
    var featureKey: String? {
        switch self {
        case .reading: return "reading_companion"
        case .writing: return "writing_correction"
        case .pronunciation: return "pronunciation"
        case .handwriting: return "handwriting"
        case .game: return "word_game"
        case .story: return "story_creation"
        case .voiceBuddy: return nil
        }
    }
}

extension EntitlementStore.Availability {
    /// What the child reads on the locked screen. No price, no purchase.
    var childMessage: String? {
        switch self {
        case .available: return nil
        case .locked(let plan) where !plan.isEmpty: return "هذا النشاط متاح في \(plan). اطلب من وليّ أمرك."
        case .locked: return AccessBlock.lockedFallback
        case .paused: return AccessBlock.pausedMessage
        }
    }

    var block: AccessBlock? {
        switch self {
        case .available: return nil
        case .locked: return .featureLocked(childMessage ?? AccessBlock.lockedFallback)
        case .paused: return .childPaused
        }
    }
}

// MARK: - The orbit's locks, through the environment

private struct LockedModulesKey: EnvironmentKey {
    static let defaultValue: Set<LearningModule> = []
}

extension EnvironmentValues {
    /// Modules to draw with a lock badge. Empty unless a screen sets it.
    var lockedModules: Set<LearningModule> {
        get { self[LockedModulesKey.self] }
        set { self[LockedModulesKey.self] = newValue }
    }
}
