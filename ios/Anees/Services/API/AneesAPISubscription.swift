import Foundation

/// The subscription endpoints: plans, the family's plan and children, AI
/// credits, and purchase verification.
///
/// Everything here is the backend's answer. The app never decides a plan, a
/// limit, a balance or what a purchase unlocks — it shows what the server says,
/// and after a purchase it asks again.
extension AneesAPI {

    func plans() async throws -> PlansCatalogue {
        try await get("plans")
    }

    func subscription() async throws -> SubscriptionState {
        try await get("subscription")
    }

    func credits() async throws -> CreditsState {
        try await get("credits")
    }

    func creditHistory(beforeId: Int? = nil, limit: Int = 30) async throws -> CreditHistoryPage {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let beforeId { query.append(URLQueryItem(name: "before_id", value: String(beforeId))) }
        return try await get("credits/history", query: query)
    }

    func setActiveChildren(_ childIds: [String]) async throws -> SubscriptionState {
        try await post("children/active", body: ActiveChildrenBody(childIds: childIds))
    }

    /// Sends a StoreKit transaction for the server to verify with Apple's
    /// certificates. Only after this succeeds may the transaction be finished.
    func verifyPurchase(signedTransaction: String, signedRenewalInfo: String?) async throws -> SubscriptionState {
        try await post("subscriptions/verify", body: VerifyPurchaseBody(
            signedTransaction: signedTransaction, signedRenewalInfo: signedRenewalInfo
        ))
    }
}

// MARK: - Bodies

private struct ActiveChildrenBody: Encodable {
    let childIds: [String]
}

private struct VerifyPurchaseBody: Encodable {
    let signedTransaction: String
    let signedRenewalInfo: String?
}

// MARK: - GET /plans

struct PlansCatalogue: Decodable, Equatable {
    let plans: [PlanInfo]
    let creditCosts: [CreditCost]

    /// Every product id the App Store should be asked about, in plan order.
    var productIds: [String] { plans.flatMap { $0.products.map(\.productId) } }

    func plan(forProduct productId: String) -> PlanInfo? {
        plans.first { $0.products.contains { $0.productId == productId } }
    }
}

struct PlanInfo: Decodable, Equatable, Identifiable {
    let plan: String
    let rank: Int
    let displayName: String
    let maxActiveChildren: Int
    let monthlyCredits: Int
    let trialCredits: Int
    let features: [String]
    let quotas: [QuotaInfo]
    let products: [ProductInfo]

    var id: String { plan }
    var isFree: Bool { products.isEmpty }

    func includes(_ feature: String) -> Bool { features.contains(feature) }
}

struct QuotaInfo: Decodable, Equatable {
    let operation: String
    let scope: String
    /// Rolling: the last N days from now.
    let windowDays: Int
    let allowance: Int
}

struct ProductInfo: Decodable, Equatable {
    let productId: String
    /// monthly | annual
    let period: String
}

struct CreditCost: Decodable, Equatable, Identifiable {
    let operation: String
    let cost: Int
    let label: String

    var id: String { operation }
}

// MARK: - GET /subscription

struct SubscriptionState: Decodable, Equatable {
    let plan: String
    let displayName: String
    /// none | active | grace_period | billing_retry
    let status: String
    let productId: String?
    let period: String?
    let isTrial: Bool
    let expiresAt: Date?
    let graceUntil: Date?
    let autoRenew: Bool?
    let renewsToPlan: String?
    let maxActiveChildren: Int
    let children: [ChildPlanState]
    let activeCount: Int
    let choiceNeeded: Bool
    let canSwitchActive: Bool
    let nextSwitchAllowedAt: Date?
    /// How often the choice may change (plan_limits.active_switch_days).
    let activeSwitchDays: Int

    var isFree: Bool { status == "none" }
}

struct ChildPlanState: Decodable, Equatable, Identifiable {
    let id: String
    let name: String
    let childNumber: Int?
    let active: Bool
    /// limit_reached | plan_change | parent_choice
    let pausedReason: String?
}

// MARK: - GET /credits

struct CreditsState: Decodable, Equatable {
    let balance: Int
    /// False on the free plan or after expiry: a kept balance cannot be spent.
    let usable: Bool
    let plan: String
    let monthlyCredits: Int
    let periodStart: Date?
    let periodEnd: Date?
}

struct CreditHistoryPage: Decodable, Equatable {
    let items: [CreditHistoryItem]
    let nextBeforeId: Int?
}

struct CreditHistoryItem: Decodable, Equatable, Identifiable {
    let id: Int
    /// spend | grant | expire | revoke
    let kind: String
    let title: String
    let childName: String?
    let amount: Int
    let pending: Bool
    let createdAt: Date
}
