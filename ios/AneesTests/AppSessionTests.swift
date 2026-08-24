import XCTest
@testable import Anees

/// The onboarding journey is entirely driven by `AppSession.phase`, so these
/// transitions *are* the flow.
@MainActor
final class AppSessionTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suiteName = "anees.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func makeSession(store: SessionStore = InMemorySessionStore()) -> AppSession {
        AppSession(
            auth: MockAuthService(latency: .milliseconds(1)),
            store: store,
            defaults: defaults
        )
    }

    // MARK: - Launch routing

    func testFirstLaunchShowsOnboarding() async {
        let session = makeSession()
        await session.restore()
        XCTAssertEqual(session.phase, .onboarding)
    }

    func testCompletingOnboardingGoesToLogin() async {
        let session = makeSession()
        await session.restore()
        session.completeOnboarding()
        XCTAssertEqual(session.phase, .unauthenticated)
        XCTAssertTrue(session.hasSeenOnboarding)
    }

    func testSecondLaunchSkipsOnboarding() async {
        let first = makeSession()
        await first.restore()
        first.completeOnboarding()

        let second = makeSession()
        await second.restore()
        XCTAssertEqual(second.phase, .unauthenticated)
    }

    // MARK: - Sign in

    func testSignInWithChildrenLandsOnPicker() async throws {
        let session = makeSession()
        try await session.signIn(
            email: MockAuthService.demoEmail,
            password: MockAuthService.demoPassword
        )
        XCTAssertEqual(session.phase, .selectingChild)
        XCTAssertEqual(session.children.count, 2)
        XCTAssertEqual(session.parent?.email, MockAuthService.demoEmail)
    }

    func testWrongPasswordThrowsInvalidCredentials() async {
        let session = makeSession()
        do {
            try await session.signIn(email: MockAuthService.demoEmail, password: "nope")
            XCTFail("expected sign-in to fail")
        } catch {
            XCTAssertEqual(error as? AuthError, .invalidCredentials)
        }
    }

    /// An unknown email must fail *identically* to a wrong password. A distinct
    /// error would let anyone probe which addresses have accounts.
    func testUnknownEmailFailsIdenticallyToWrongPassword() async {
        let session = makeSession()
        do {
            try await session.signIn(email: "nobody@anees.app", password: "anees1234")
            XCTFail("expected sign-in to fail")
        } catch {
            XCTAssertEqual(error as? AuthError, .invalidCredentials)
        }
    }

    func testEmailIsCaseInsensitive() async throws {
        let session = makeSession()
        try await session.signIn(
            email: MockAuthService.demoEmail.uppercased(),
            password: MockAuthService.demoPassword
        )
        XCTAssertEqual(session.phase, .selectingChild)
    }

    // MARK: - Registration

    func testNewAccountNeedsAChildProfile() async throws {
        let session = makeSession()
        try await session.register(name: "أبو خالد", email: "khalid@anees.app", password: "anees1234")
        XCTAssertEqual(session.phase, .needsChildProfile)
        XCTAssertTrue(session.children.isEmpty)
    }

    func testDuplicateEmailIsRejected() async {
        let session = makeSession()
        do {
            try await session.register(
                name: "شخص آخر",
                email: MockAuthService.demoEmail,
                password: "anees1234"
            )
            XCTFail("expected registration to fail")
        } catch {
            XCTAssertEqual(error as? AuthError, .emailAlreadyRegistered)
        }
    }

    func testWeakPasswordIsRejectedServerSide() async {
        let session = makeSession()
        do {
            try await session.register(name: "أم ليان", email: "layan@anees.app", password: "123")
            XCTFail("expected registration to fail")
        } catch {
            XCTAssertEqual(error as? AuthError, .weakPassword)
        }
    }

    // MARK: - Children

    func testCreatingAChildActivatesIt() async throws {
        let session = makeSession()
        try await session.register(name: "أم نورة", email: "noura@anees.app", password: "anees1234")

        var draft = NewChildDraft()
        draft.name = "نورة"
        draft.age = 7
        draft.avatar = .rabbit
        draft.level = .beginner
        try await session.createChild(draft)

        XCTAssertEqual(session.children.count, 1)
        XCTAssertEqual(session.children.first?.name, "نورة")
        if case .active(let child) = session.phase {
            XCTAssertEqual(child.name, "نورة")
        } else {
            XCTFail("expected .active, got \(session.phase)")
        }
    }

    func testChildNameIsTrimmed() async throws {
        let session = makeSession()
        try await session.register(name: "أم نورة", email: "noura2@anees.app", password: "anees1234")

        var draft = NewChildDraft()
        draft.name = "  نورة  "
        try await session.createChild(draft)

        XCTAssertEqual(session.children.first?.name, "نورة")
    }

    /// Switching child must not sign the parent out.
    func testDeselectingChildReturnsToPickerNotLogin() async throws {
        let session = makeSession()
        try await session.signIn(
            email: MockAuthService.demoEmail,
            password: MockAuthService.demoPassword
        )
        let child = try XCTUnwrap(session.children.first)
        session.select(child)
        XCTAssertEqual(session.phase, .active(child))

        session.deselectChild()
        XCTAssertEqual(session.phase, .selectingChild)
        XCTAssertNotNil(session.parent)
    }

    // MARK: - Sign out and persistence

    func testSignOutClearsEverything() async throws {
        let store = InMemorySessionStore()
        let session = makeSession(store: store)
        try await session.signIn(
            email: MockAuthService.demoEmail,
            password: MockAuthService.demoPassword
        )
        await session.signOut()

        XCTAssertEqual(session.phase, .unauthenticated)
        XCTAssertNil(session.parent)
        XCTAssertTrue(session.children.isEmpty)
        XCTAssertNil(store.load())
    }

    func testSessionSurvivesRelaunch() async throws {
        let store = InMemorySessionStore()
        let first = makeSession(store: store)
        try await first.signIn(
            email: MockAuthService.demoEmail,
            password: MockAuthService.demoPassword
        )
        XCTAssertNotNil(store.load())

        let second = makeSession(store: store)
        await second.restore()
        XCTAssertEqual(second.phase, .selectingChild)
        XCTAssertEqual(second.parent?.email, MockAuthService.demoEmail)
    }

    func testExpiredSessionIsDiscarded() async throws {
        let expired = AuthSession(
            accessToken: "stale",
            refreshToken: "stale",
            expiresAt: .now.addingTimeInterval(-3600),
            parent: Parent(id: "p", name: "أم سارة", email: "sara@anees.app")
        )
        let store = InMemorySessionStore(initial: expired)

        let session = makeSession(store: store)
        await session.restore()

        XCTAssertEqual(session.phase, .onboarding)
        XCTAssertNil(store.load(), "expired session should be cleared, not left to fail later")
        XCTAssertNil(session.parent)
    }
}
