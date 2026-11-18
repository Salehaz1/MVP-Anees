import Foundation
import SwiftUI

/// The app's single source of truth for who is signed in and which child is using
/// the device.
///
/// Every screen transition in the onboarding flow is a consequence of `phase`
/// changing, rather than a view pushing the next view. That keeps the flow
/// describable in one place and means restoring a session on launch lands in the
/// right screen without replaying the whole journey.
@MainActor
final class AppSession: ObservableObject {

    enum Phase: Equatable {
        /// Restoring a persisted session. First frame only.
        case launching
        /// First run — the Anees introduction has not been seen.
        case onboarding
        /// No valid session.
        case unauthenticated
        /// Signed in, but the parent has not created a child profile yet.
        case needsChildProfile
        /// Signed in with children to choose between.
        case selectingChild
        /// A child is using the app.
        case active(Child)
    }

    @Published private(set) var phase: Phase = .launching
    @Published private(set) var parent: Parent?
    @Published private(set) var children: [Child] = []

    private let auth: AuthService
    private let store: SessionStore
    private let defaults: UserDefaults
    private let urlCache: URLCache
    private let temporaryDirectory: URL

    private var session: AuthSession?

    /// Client for the Anees backend.
    ///
    /// Reads the token from the live session on each call rather than capturing
    /// it, so a refreshed session is picked up without rebuilding anything.
    private(set) lazy var api: AneesAPI = AneesAPI(
        tokenProvider: { [weak self] in await self?.accessToken },
        onUnauthorized: { [weak self] in
            // The backend rejected the token, so no retry can succeed. Signing
            // out here — rather than in each screen — means a dead session can
            // only ever produce one outcome.
            await self?.handleUnauthorized()
        }
    )

    /// What the family's plan allows — features, the active-children limit,
    /// who is paused — from `GET /subscription` and `GET /plans`. Screens read
    /// it to draw locks; the server enforces the same rules on every request.
    private(set) lazy var entitlements = EntitlementStore(api: api)

    /// Signs out after the backend rejects the session.
    ///
    /// Guarded so several in-flight requests failing at once produce one sign
    /// out rather than a burst of them.
    private func handleUnauthorized() async {
        guard session != nil else { return }
        await signOut()
    }

    private var accessToken: String? {
        session?.accessToken
    }

    private static let onboardingSeenKey = "anees.onboarding.seen"

    init(
        auth: AuthService,
        store: SessionStore = KeychainSessionStore(),
        defaults: UserDefaults = .standard,
        urlCache: URLCache = .shared,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) {
        self.auth = auth
        self.store = store
        self.defaults = defaults
        self.urlCache = urlCache
        self.temporaryDirectory = temporaryDirectory
    }

    // MARK: - Launch

    /// Opens on the login screen, every launch.
    ///
    /// No session is carried across launches and the onboarding intro is not
    /// shown first: signing in is always the first thing the app asks for. The
    /// stored session is cleared rather than left in the Keychain, because a
    /// token kept but never restored is one that expires unnoticed — which is
    /// how a stale session used to strand the parent on a screen whose every
    /// request came back "انتهت الجلسة".
    func restore() async {
        try? store.clear()
        session = nil
        parent = nil
        children = []
        phase = .unauthenticated
    }

    var hasSeenOnboarding: Bool {
        defaults.bool(forKey: Self.onboardingSeenKey)
    }

    func completeOnboarding() {
        defaults.set(true, forKey: Self.onboardingSeenKey)
        phase = .unauthenticated
    }

    // MARK: - Auth

    func signIn(email: String, password: String) async throws {
        let session = try await auth.signIn(email: email, password: password)
        try await adopt(session)
    }

    func register(name: String, email: String, password: String) async throws {
        let session = try await auth.register(name: name, email: email, password: password)
        try await adopt(session)
    }

    func sendPasswordReset(email: String) async throws {
        try await auth.sendPasswordReset(email: email)
    }

    func signOut() async {
        try? await auth.signOut()
        try? store.clear()
        session = nil
        parent = nil
        children = []
        entitlements.clear()
        phase = .unauthenticated
    }

    // MARK: - Account deletion

    /// What the gated deletion screen needs. `store` is the app's StoreKit
    /// service, which is not owned here.
    func accountDeletionContext(store: StoreService) -> AccountDeletionContext {
        AccountDeletionContext(
            api: api,
            childNames: children.map(\.name),
            deviceHasSubscription: { await store.hasCurrentSubscription() },
            purgeLocalData: { [weak self] in
                self?.purgeLocalAccountData()
                store.clearAccountState()
            },
            finish: { [weak self] in self?.completeAccountDeletion() }
        )
    }

    /// Removes everything this device keeps about the deleted family: the
    /// session in the Keychain, entitlements, the games' records for every
    /// child, cached server responses and any recording left in the
    /// temporary folder. The phase is unchanged, so the "حُذف حسابك" screen
    /// stays up; `completeAccountDeletion` then leaves for sign-in.
    ///
    /// Kept: whether the introduction was seen and whether the orbit was
    /// turned once — about the device, not the family.
    func purgeLocalAccountData() {
        try? store.clear()
        entitlements.clear()
        GamesProgress.removeAllRecords(defaults: defaults)
        urlCache.removeAllCachedResponses()
        AudioRecorder.removeLeftoverRecordings(in: temporaryDirectory)
    }

    /// After the server deleted the account. No call to Supabase's sign-out:
    /// the account and every session of it are already gone.
    func completeAccountDeletion() {
        purgeLocalAccountData()
        session = nil
        parent = nil
        children = []
        phase = .unauthenticated
    }

    // MARK: - Children

    func createChild(_ draft: NewChildDraft) async throws {
        guard let parentId = parent?.id else { throw AuthError.sessionExpired }
        let child = try await auth.createChild(draft, parentId: parentId)
        children.append(child)
        // The database may have created them paused (the family was at its
        // limit); the server's answer says which.
        await entitlements.refresh()
        phase = .active(child)
    }

    func select(_ child: Child) {
        phase = .active(child)
    }

    /// Returns to the child picker without signing the parent out — the "switch
    /// child" action, distinct from logout.
    func deselectChild() {
        phase = children.isEmpty ? .needsChildProfile : .selectingChild
    }

    /// Re-reads the active child so streak, points, and level progress reflect
    /// activity finished since the screen was opened.
    ///
    /// Failures are swallowed: this runs on pull-to-refresh and on returning to
    /// the home screen, and an error banner over slightly stale numbers would be
    /// worse than the stale numbers.
    func refreshActiveChild() async {
        guard case .active(let current) = phase, let parentId = parent?.id else { return }

        do {
            let latest = try await auth.children(forParent: parentId)
            children = latest
            if let updated = latest.first(where: { $0.id == current.id }) {
                phase = .active(updated)
            }
        } catch {
            // Keep showing what we have.
        }
    }

    // MARK: - Internals

    private func adopt(_ session: AuthSession) async throws {
        try store.save(session)
        self.session = session
        self.parent = session.parent
        await loadChildren(for: session.parent.id)
    }

    private func loadChildren(for parentId: String) async {
        do {
            children = try await auth.children(forParent: parentId)
        } catch {
            // A failed child fetch must not strand the parent on the splash
            // screen. Treat it as "no children yet" — the profile screen can
            // retry, and creating a duplicate is recoverable where a dead end
            // is not.
            children = []
        }
        phase = children.isEmpty ? .needsChildProfile : .selectingChild
        Task { await entitlements.refresh() }
    }
}
