import Foundation

/// A parent account. Owns one or more child profiles.
///
/// Deliberately carries no credentials — the password never leaves the auth
/// service, and the session token lives in `AuthSession`, not here.
struct Parent: Codable, Identifiable, Equatable, Sendable {
    let id: String
    var name: String
    var email: String
    var createdAt: Date

    init(id: String, name: String, email: String, createdAt: Date = .now) {
        self.id = id
        self.name = name
        self.email = email
        self.createdAt = createdAt
    }
}

/// An authenticated session.
///
/// Shaped to match what Supabase Auth returns in Phase 5, so persisting and
/// restoring it does not change when the mock service is replaced.
struct AuthSession: Codable, Equatable, Sendable {
    let accessToken: String
    let refreshToken: String
    let expiresAt: Date
    let parent: Parent

    var isExpired: Bool { Date.now >= expiresAt }
}
