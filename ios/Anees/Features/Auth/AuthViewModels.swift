import Foundation

/// Shared submit-state machine for the auth forms.
///
/// Field errors and the form-level error are kept apart on purpose. A field error
/// is the user's to fix and sits under the input; a form error came from the
/// server and belongs above the button. Merging them puts "تعذّر الاتصال" under
/// the password box, which reads as "your password is wrong".
@MainActor
class FormViewModel: ObservableObject {
    @Published var isSubmitting = false
    @Published var formError: String?
    @Published var fieldErrors: [String: String] = [:]

    func error(for field: String) -> String? { fieldErrors[field] }

    func clearErrors() {
        formError = nil
        fieldErrors = [:]
    }

    /// Runs `work`, mapping thrown errors onto `formError`.
    /// Returns whether it succeeded, so callers can branch without inspecting state.
    @discardableResult
    func submit(_ work: () async throws -> Void) async -> Bool {
        isSubmitting = true
        formError = nil
        defer { isSubmitting = false }

        do {
            try await work()
            return true
        } catch let error as AuthError {
            formError = error.errorDescription
            return false
        } catch {
            formError = AuthError.unknown("\(error)").errorDescription
            return false
        }
    }
}

// MARK: - Login

@MainActor
final class LoginViewModel: FormViewModel {
    @Published var email = ""
    @Published var password = ""
    @Published var infoMessage: String?

    private let session: AppSession

    init(session: AppSession) {
        self.session = session
    }

    func signIn() async {
        guard validate() else { return }
        await submit {
            try await session.signIn(email: email, password: password)
        }
    }

    /// Google sign-in is in the approved design but needs an OAuth provider, which
    /// arrives with Supabase Auth in Phase 5. Saying so plainly beats a button that
    /// silently does nothing.
    func signInWithGoogle() {
        infoMessage = "الدخول باستخدام Google سيتوفر قريبًا"
    }

    private func validate() -> Bool {
        var errors: [String: String] = [:]
        errors["email"] = Validation.email(email)
        errors["password"] = Validation.password(password)
        fieldErrors = errors.compactMapValues { $0 }
        return fieldErrors.isEmpty
    }
}

// MARK: - Register

@MainActor
final class RegisterViewModel: FormViewModel {
    @Published var name = ""
    @Published var email = ""
    @Published var password = ""
    @Published var confirmation = ""
    /// Set when Supabase accepted the signup but requires the emailed link to be
    /// clicked before the account works. This is a success, not a failure, and
    /// the view renders it as one.
    @Published var awaitingEmailConfirmation = false

    private let session: AppSession

    init(session: AppSession) {
        self.session = session
    }

    func register() async {
        guard validate() else { return }

        isSubmitting = true
        formError = nil
        defer { isSubmitting = false }

        do {
            try await session.register(name: name, email: email, password: password)
        } catch AuthError.emailConfirmationRequired {
            awaitingEmailConfirmation = true
        } catch let error as AuthError {
            formError = error.errorDescription
        } catch {
            formError = AuthError.unknown("\(error)").errorDescription
        }
    }

    private func validate() -> Bool {
        var errors: [String: String] = [:]
        errors["name"] = Validation.name(name)
        errors["email"] = Validation.email(email)
        errors["password"] = Validation.password(password)
        errors["confirmation"] = Validation.passwordConfirmation(confirmation, matches: password)
        fieldErrors = errors.compactMapValues { $0 }
        return fieldErrors.isEmpty
    }
}

// MARK: - Forgot password

@MainActor
final class ForgotPasswordViewModel: FormViewModel {
    @Published var email = ""
    @Published var didSend = false

    private let session: AppSession

    init(session: AppSession) {
        self.session = session
    }

    /// Reports success regardless of whether the address is registered — see
    /// `MockAuthService.sendPasswordReset`. Confirming which emails have accounts
    /// would turn this form into an account-enumeration oracle.
    func send() async {
        guard validate() else { return }
        let succeeded = await submit {
            try await session.sendPasswordReset(email: email)
        }
        if succeeded { didSend = true }
    }

    private func validate() -> Bool {
        fieldErrors = ["email": Validation.email(email)].compactMapValues { $0 }
        return fieldErrors.isEmpty
    }
}
