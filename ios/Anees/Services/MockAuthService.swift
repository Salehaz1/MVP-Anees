import Foundation

/// In-memory `AuthService` for building and testing the UI before Supabase lands
/// in Phase 5.
///
/// It deliberately behaves like a real backend rather than always succeeding:
/// requests take time, wrong passwords fail, duplicate emails are rejected, and
/// the same weak-password rule the server will enforce is applied here. UI built
/// against a service that never fails has no error states, and those are the
/// screens that get skipped and then shipped broken.
actor MockAuthService: AuthService {

    /// A seeded account so the app is usable immediately.
    /// These credentials are fake fixtures for local development only.
    static let demoEmail = "sara@anees.app"
    static let demoPassword = "anees1234"

    private struct Account {
        let parent: Parent
        let password: String
    }

    private var accounts: [String: Account] = [:]
    private var childrenByParent: [String: [Child]] = [:]

    /// Simulated round-trip. Long enough that loading states are visible and get
    /// designed properly, short enough not to slow development down.
    private let latency: Duration

    init(latency: Duration = .milliseconds(600), seedDemoAccount: Bool = true) {
        self.latency = latency
        if seedDemoAccount {
            let parent = Parent(
                id: "parent-demo",
                name: "أم سارة",
                email: Self.demoEmail
            )
            accounts[Self.demoEmail] = Account(parent: parent, password: Self.demoPassword)
            childrenByParent[parent.id] = [
                Child(
                    id: "child-sara",
                    parentId: parent.id,
                    name: "سارة",
                    age: 8,
                    avatar: .cat,
                    level: .intermediate,
                    points: 1240,
                    streakDays: 7,
                    levelProgress: 0.6
                ),
                Child(
                    id: "child-omar",
                    parentId: parent.id,
                    name: "عمر",
                    age: 6,
                    avatar: .lion,
                    level: .beginner,
                    points: 320,
                    streakDays: 2,
                    levelProgress: 0.25
                )
            ]
        }
    }

    // MARK: - Auth

    func signIn(email: String, password: String) async throws -> AuthSession {
        try await simulateRoundTrip()

        let key = Self.normalize(email)
        guard let account = accounts[key], account.password == password else {
            throw AuthError.invalidCredentials
        }
        return Self.makeSession(for: account.parent)
    }

    func register(name: String, email: String, password: String) async throws -> AuthSession {
        try await simulateRoundTrip()

        let key = Self.normalize(email)
        guard accounts[key] == nil else {
            throw AuthError.emailAlreadyRegistered
        }
        guard password.count >= Validation.minimumPasswordLength else {
            throw AuthError.weakPassword
        }

        let parent = Parent(
            id: "parent-\(UUID().uuidString.prefix(8))",
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            email: key
        )
        accounts[key] = Account(parent: parent, password: password)
        childrenByParent[parent.id] = []

        return Self.makeSession(for: parent)
    }

    /// Always reports success, whatever the address.
    ///
    /// This mirrors what the real endpoint must do: replying "no such account"
    /// would let anyone test whether an email is registered. The user is told an
    /// email was sent either way.
    func sendPasswordReset(email: String) async throws {
        try await simulateRoundTrip()
    }

    func signOut() async throws {
        try await simulateRoundTrip()
    }

    // MARK: - Children

    func children(forParent parentId: String) async throws -> [Child] {
        try await simulateRoundTrip()
        return childrenByParent[parentId] ?? []
    }

    func createChild(_ draft: NewChildDraft, parentId: String) async throws -> Child {
        try await simulateRoundTrip()

        let child = Child(
            id: "child-\(UUID().uuidString.prefix(8))",
            parentId: parentId,
            name: draft.name.trimmingCharacters(in: .whitespacesAndNewlines),
            age: draft.age,
            avatar: draft.avatar,
            level: draft.level
        )
        childrenByParent[parentId, default: []].append(child)
        return child
    }

    // MARK: - Helpers

    private func simulateRoundTrip() async throws {
        try await Task.sleep(for: latency)
    }

    private static func normalize(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func makeSession(for parent: Parent) -> AuthSession {
        AuthSession(
            accessToken: "mock-access-\(UUID().uuidString)",
            refreshToken: "mock-refresh-\(UUID().uuidString)",
            expiresAt: .now.addingTimeInterval(60 * 60),
            parent: parent
        )
    }
}
