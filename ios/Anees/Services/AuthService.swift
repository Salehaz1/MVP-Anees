import Foundation

/// Everything authentication-related the app can ask for.
///
/// Views and view models depend on this protocol, never on a concrete service, so
/// Phase 5 replaces `MockAuthService` with a Supabase-backed implementation
/// without touching a single view.
protocol AuthService: Sendable {
    func signIn(email: String, password: String) async throws -> AuthSession
    func register(name: String, email: String, password: String) async throws -> AuthSession
    func sendPasswordReset(email: String) async throws
    func signOut() async throws

    func children(forParent parentId: String) async throws -> [Child]
    func createChild(_ draft: NewChildDraft, parentId: String) async throws -> Child
}

/// Failures the UI knows how to present.
///
/// Every case carries an Arabic message written for a parent, not a developer.
/// `.invalidCredentials` deliberately does not say whether it was the email or the
/// password that was wrong — telling an attacker which half they got right turns
/// the login form into an account-enumeration oracle.
enum AuthError: LocalizedError, Equatable {
    case invalidCredentials
    case emailAlreadyRegistered
    case weakPassword
    /// The account exists but the email has not been confirmed yet. Supabase is
    /// configured with `mailer_autoconfirm` off, so signup creates a user with
    /// no session until the link in the email is clicked.
    case emailConfirmationRequired
    case rateLimited
    case network
    case sessionExpired
    case unknown(String)

    var errorDescription: String? {
        switch self {
        case .invalidCredentials:
            return "البريد الإلكتروني أو كلمة المرور غير صحيحة"
        case .emailAlreadyRegistered:
            return "هذا البريد الإلكتروني مسجّل بالفعل. جرّب تسجيل الدخول"
        case .weakPassword:
            return "كلمة المرور ضعيفة. اختر كلمة مرور أطول"
        case .emailConfirmationRequired:
            return "أرسلنا رابط تأكيد إلى بريدك. افتحه لتفعيل الحساب ثم سجّل الدخول"
        case .rateLimited:
            return "محاولات كثيرة. انتظر قليلًا ثم حاول مرة أخرى"
        case .network:
            return "تعذّر الاتصال. تحقق من الإنترنت وحاول مرة أخرى"
        case .sessionExpired:
            return "انتهت الجلسة. الرجاء تسجيل الدخول مرة أخرى"
        case .unknown:
            return "حدث خطأ غير متوقع. حاول مرة أخرى"
        }
    }
}
