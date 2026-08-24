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
        case .network:
            return "تعذّر الاتصال. تحقق من الإنترنت وحاول مرة أخرى"
        case .sessionExpired:
            return "انتهت الجلسة. الرجاء تسجيل الدخول مرة أخرى"
        case .unknown:
            return "حدث خطأ غير متوقع. حاول مرة أخرى"
        }
    }
}
