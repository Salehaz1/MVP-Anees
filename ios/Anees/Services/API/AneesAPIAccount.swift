import Foundation

/// Account deletion (App Store guideline 5.1.1(v)).
///
/// The server does the deleting, with the service role the app never holds.
/// The account is always the one in the token; nothing the app sends can name
/// another.
protocol AccountDeletionAPI: Sendable {
    func accountDeletionPreview() async throws -> AccountDeletionPreview
    func deleteAccount(password: String) async throws -> AccountDeletionResult
}

extension AneesAPI: AccountDeletionAPI {

    /// What the confirmation screen shows: whether Apple still bills a
    /// subscription, and whether deletion is locked by wrong passwords.
    func accountDeletionPreview() async throws -> AccountDeletionPreview {
        try await get("account/deletion")
    }

    /// Deletes the account after the server checks the password again with
    /// Supabase Auth. Safe to retry: an account already deleted answers
    /// `deleted` again.
    func deleteAccount(password: String) async throws -> AccountDeletionResult {
        try await post("account/delete", body: DeleteAccountBody(password: password))
    }
}

private struct DeleteAccountBody: Encodable {
    let password: String
}

struct AccountDeletionPreview: Decodable, Equatable {
    let subscriptionStillBilling: Bool
    let plan: String?
    let planName: String?
    let renewsAt: Date?
    let lockedUntil: Date?
}

struct AccountDeletionResult: Decodable, Equatable {
    let status: String
    let subscriptionStillBilling: Bool
}

/// The error codes the deletion endpoint answers with. None is a 401, so a
/// wrong password never signs the parent out.
enum AccountDeletionErrorCode {
    static let wrongPassword = "wrong_password"
    static let locked = "password_attempts_exceeded"
    static let authBusy = "password_check_busy"
    static let failed = "account_deletion_failed"
    static let unknown = "account_deletion_unknown"
}
