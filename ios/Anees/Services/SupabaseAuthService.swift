import Foundation

/// `AuthService` backed by Supabase: GoTrue for authentication, PostgREST for
/// child profiles.
///
/// Child CRUD goes to PostgREST directly rather than through FastAPI. That is a
/// deliberate split, not a shortcut: the build spec's rule is that the *LLM* is
/// never reachable from the client, and it is not — every AI call goes through
/// FastAPI. Plain ownership-scoped CRUD is already protected by Row Level
/// Security in the database, which is a stronger boundary than an application
/// check, and routing it through the backend would add a hop that enforces
/// nothing the database is not already enforcing. If Phase 6 decides to
/// centralise it anyway, only this file changes — `AuthService` does not.
actor SupabaseAuthService: AuthService {

    private let http: SupabaseHTTP

    init(http: SupabaseHTTP) {
        self.http = http
    }

    init() {
        self.http = SupabaseHTTP(
            baseURL: AppConfig.supabaseURL,
            anonKey: AppConfig.supabaseAnonKey
        )
    }

    // MARK: - Authentication

    func signIn(email: String, password: String) async throws -> AuthSession {
        do {
            let token: TokenResponse = try await http.request(
                .post,
                path: "auth/v1/token",
                query: [URLQueryItem(name: "grant_type", value: "password")],
                body: PasswordGrant(email: normalize(email), password: password)
            )
            return try await session(from: token)
        } catch let error as SupabaseError {
            throw Self.mapped(error)
        }
    }

    func register(name: String, email: String, password: String) async throws -> AuthSession {
        do {
            let response: SignUpResponse = try await http.request(
                .post,
                path: "auth/v1/signup",
                body: SignUpRequest(
                    email: normalize(email),
                    password: password,
                    data: ["name": name.trimmingCharacters(in: .whitespacesAndNewlines)]
                )
            )

            // The project has email confirmation enabled (mailer_autoconfirm is
            // off), so signup returns a user with no session — the account is not
            // usable until the link in the email is clicked. Surfacing this as a
            // distinct error lets the UI say so instead of failing opaquely.
            guard let accessToken = response.accessToken,
                  let refreshToken = response.refreshToken else {
                throw AuthError.emailConfirmationRequired
            }

            return try await self.session(
                from: TokenResponse(
                    accessToken: accessToken,
                    refreshToken: refreshToken,
                    expiresIn: response.expiresIn ?? 3600,
                    user: response.user
                )
            )
        } catch let error as SupabaseError {
            throw Self.mapped(error)
        }
    }

    func sendPasswordReset(email: String) async throws {
        do {
            try await http.requestData(
                .post,
                path: "auth/v1/recover",
                body: EmailOnly(email: normalize(email))
            )
        } catch let error as SupabaseError {
            // GoTrue rate-limits this endpoint. Any other failure is swallowed
            // on purpose: reporting "no such account" would let anyone test which
            // addresses are registered.
            if case .api(let status, _) = error, status == 429 {
                throw AuthError.rateLimited
            }
        }
    }

    func signOut() async throws {
        // Best-effort. The local session is cleared by AppSession regardless —
        // a failed server-side revocation must not trap the user in a signed-in
        // state they asked to leave.
        _ = try? await http.requestData(.post, path: "auth/v1/logout")
    }

    /// Exchanges a refresh token for a fresh session.
    func refresh(_ refreshToken: String) async throws -> AuthSession {
        do {
            let token: TokenResponse = try await http.request(
                .post,
                path: "auth/v1/token",
                query: [URLQueryItem(name: "grant_type", value: "refresh_token")],
                body: RefreshGrant(refreshToken: refreshToken)
            )
            return try await session(from: token)
        } catch let error as SupabaseError {
            throw Self.mapped(error)
        }
    }

    // MARK: - Children

    func children(forParent parentId: String) async throws -> [Child] {
        // No parent_id filter is sent. RLS already restricts the result to the
        // caller's own children, and filtering client-side would imply the
        // server trusts a client-supplied owner id — which is exactly the
        // pattern RLS exists to make unnecessary.
        do {
            let rows: [ChildRow] = try await http.request(
                .get,
                path: "rest/v1/children",
                query: [
                    URLQueryItem(name: "select", value: "*"),
                    URLQueryItem(name: "order", value: "created_at.asc")
                ],
                accessToken: try await currentAccessToken()
            )
            return rows.map(\.child)
        } catch let error as SupabaseError {
            throw Self.mapped(error)
        }
    }

    func createChild(_ draft: NewChildDraft, parentId: String) async throws -> Child {
        do {
            let rows: [ChildRow] = try await http.request(
                .post,
                path: "rest/v1/children",
                body: NewChildRow(
                    parentId: parentId,
                    name: draft.name.trimmingCharacters(in: .whitespacesAndNewlines),
                    age: draft.age,
                    avatar: draft.avatar.rawValue,
                    level: draft.level.rawValue
                ),
                accessToken: try await currentAccessToken(),
                headers: ["Prefer": "return=representation"]
            )
            guard let created = rows.first else {
                throw AuthError.unknown("insert returned no row")
            }
            return created.child
        } catch let error as SupabaseError {
            throw Self.mapped(error)
        }
    }

    // MARK: - Token plumbing

    /// The access token for data requests.
    ///
    /// Held by the actor so PostgREST calls carry the user's JWT rather than the
    /// anon key — without it every query resolves to the `anon` role and RLS
    /// correctly returns nothing.
    private var accessToken: String?

    private func currentAccessToken() async throws -> String {
        guard let accessToken else { throw AuthError.sessionExpired }
        return accessToken
    }

    /// Adopts a token so subsequent data calls are authenticated.
    func adopt(accessToken: String) {
        self.accessToken = accessToken
    }

    private func session(from token: TokenResponse) async throws -> AuthSession {
        guard let user = token.user else {
            throw AuthError.unknown("token response carried no user")
        }
        accessToken = token.accessToken

        return AuthSession(
            accessToken: token.accessToken,
            refreshToken: token.refreshToken,
            expiresAt: .now.addingTimeInterval(TimeInterval(token.expiresIn)),
            parent: Parent(
                id: user.id,
                name: user.userMetadata?["name"]?.value as? String ?? "ولي الأمر",
                email: user.email ?? "",
                createdAt: user.createdAt ?? .now
            )
        )
    }

    private func normalize(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Maps Supabase failures onto the app's own error vocabulary.
    ///
    /// Deliberately collapses "no such user" and "wrong password" into a single
    /// `.invalidCredentials`, matching what the mock does — distinguishing them
    /// would turn the login form into an account-enumeration oracle.
    private static func mapped(_ error: SupabaseError) -> AuthError {
        switch error {
        case .transport:
            return .network
        case .badURL, .decoding:
            return .unknown("\(error)")
        case .api(let status, let detail):
            let code = detail.code?.lowercased() ?? ""
            let message = detail.message?.lowercased() ?? ""

            if code.contains("user_already_exists")
                || code.contains("email_exists")
                || message.contains("already registered") {
                return .emailAlreadyRegistered
            }
            if code.contains("weak_password") || message.contains("password should be") {
                return .weakPassword
            }
            if code.contains("email_not_confirmed") || message.contains("not confirmed") {
                return .emailConfirmationRequired
            }
            if status == 429 {
                return .rateLimited
            }
            if status == 400 || status == 401 {
                return .invalidCredentials
            }
            return .unknown(detail.message ?? "HTTP \(status)")
        }
    }
}

// MARK: - Wire types

private struct PasswordGrant: Encodable {
    let email: String
    let password: String
}

private struct RefreshGrant: Encodable {
    let refreshToken: String
}

private struct EmailOnly: Encodable {
    let email: String
}

private struct SignUpRequest: Encodable {
    let email: String
    let password: String
    /// Lands in `auth.users.raw_user_meta_data`, which the `handle_new_user`
    /// trigger reads to populate `parents.name`.
    let data: [String: String]
}

private struct TokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String
    let expiresIn: Int
    let user: SupabaseUser?
}

/// Signup returns either a full session or a bare user, depending on whether
/// email confirmation is required.
private struct SignUpResponse: Decodable {
    let accessToken: String?
    let refreshToken: String?
    let expiresIn: Int?
    let user: SupabaseUser?

    private enum CodingKeys: String, CodingKey {
        case accessToken, refreshToken, expiresIn, user
        case id, email, createdAt, userMetadata
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accessToken = try container.decodeIfPresent(String.self, forKey: .accessToken)
        refreshToken = try container.decodeIfPresent(String.self, forKey: .refreshToken)
        expiresIn = try container.decodeIfPresent(Int.self, forKey: .expiresIn)

        if let nested = try container.decodeIfPresent(SupabaseUser.self, forKey: .user) {
            user = nested
        } else if let id = try container.decodeIfPresent(String.self, forKey: .id) {
            // Confirmation-required signup returns the user at the top level.
            user = SupabaseUser(
                id: id,
                email: try container.decodeIfPresent(String.self, forKey: .email),
                createdAt: try container.decodeIfPresent(Date.self, forKey: .createdAt),
                userMetadata: try container.decodeIfPresent(
                    [String: JSONValue].self, forKey: .userMetadata
                )
            )
        } else {
            user = nil
        }
    }
}

private struct SupabaseUser: Decodable {
    let id: String
    let email: String?
    let createdAt: Date?
    let userMetadata: [String: JSONValue]?
}

/// Minimal dynamic JSON, only enough to read `user_metadata.name`.
struct JSONValue: Decodable {
    let value: Any

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let string = try? container.decode(String.self) { value = string }
        else if let int = try? container.decode(Int.self) { value = int }
        else if let double = try? container.decode(Double.self) { value = double }
        else if let bool = try? container.decode(Bool.self) { value = bool }
        else { value = "" }
    }
}

private struct ChildRow: Decodable {
    let id: String
    let childNumber: Int?
    let parentId: String
    let name: String
    let age: Int
    let avatar: String
    let level: String
    let points: Int
    let streakDays: Int
    let levelProgress: Double
    let createdAt: Date?

    var child: Child {
        Child(
            id: id,
            number: childNumber,
            parentId: parentId,
            name: name,
            age: age,
            // Unknown values fall back rather than dropping the row. A child
            // whose avatar string the app does not recognise should still be
            // usable, not invisible.
            avatar: Avatar(rawValue: avatar) ?? .owl,
            level: LearningLevel(rawValue: level) ?? .beginner,
            points: points,
            streakDays: streakDays,
            levelProgress: levelProgress,
            createdAt: createdAt ?? .now
        )
    }
}

private struct NewChildRow: Encodable {
    let parentId: String
    let name: String
    let age: Int
    let avatar: String
    let level: String
}
