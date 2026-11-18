import Foundation

/// Why an activity cannot go ahead when the reason is the family's plan, not
/// a fault: only a parent can change it.
///
/// Built from the server's stable error codes. What a child reads is decided
/// here and never mentions a price, a purchase or credits — the parent sees
/// those after the gate.
enum AccessBlock: Equatable {
    /// The plan does not include the activity. The server's message names
    /// the plan that does, from configuration ("هذا النشاط متاح في أنيس بلس…").
    case featureLocked(String)
    /// The family's credits ran out. The child is not told so.
    case needsParent
    /// The child is above the plan's active-children limit.
    case childPaused
    /// A free allowance is used up for its rolling window.
    case quotaReached(String)
    /// Adding or activating a child past the limit (parent screens).
    case childLimitReached(String)

    init?(code: String?, serverMessage: String?) {
        switch code {
        case "feature_locked":
            self = .featureLocked(serverMessage ?? Self.lockedFallback)
        case "insufficient_credits":
            self = .needsParent
        case "child_paused":
            self = .childPaused
        case "free_quota_reached":
            self = .quotaReached(serverMessage ?? "انتهت المحاولات المتاحة الآن. حاول لاحقًا")
        case "child_limit_reached":
            self = .childLimitReached(serverMessage ?? "وصلت إلى الحد الأقصى للأطفال النشطين في خطتك")
        default:
            return nil
        }
    }

    static let lockedFallback = "هذا النشاط غير متاح في خطتك الآن. اطلب من وليّ أمرك."
    static let needsParentMessage = "أنيس يحتاج مساعدة وليّ أمرك"
    static let pausedMessage = "اطلب من وليّ أمرك تفعيل حسابك"

    /// What the child reads.
    var message: String {
        switch self {
        case .featureLocked(let text): return text
        case .needsParent: return Self.needsParentMessage
        case .childPaused: return Self.pausedMessage
        case .quotaReached(let text): return text
        case .childLimitReached(let text): return text
        }
    }

    /// Where the parent lands once past the gate.
    var parentDestination: SubscriptionRoute? {
        switch self {
        case .featureLocked, .quotaReached: return .plans
        case .childPaused, .childLimitReached: return .activeChildren
        case .needsParent: return .credits
        }
    }
}
