import SwiftUI

@main
struct AneesApp: App {
    /// Composition root.
    ///
    /// The whole app depends on the `AuthService` protocol, so which
    /// implementation is used is decided here and nowhere else. Set
    /// `ANEES_USE_MOCK=1` in the scheme's environment to develop against
    /// `MockAuthService` without touching the real project — useful for building
    /// UI offline, and for demoing without creating accounts.
    @StateObject private var session = AppSession(
        auth: AppConfig.usesMockBackend ? MockAuthService() : SupabaseAuthService()
    )

    /// StoreKit 2. Created and started at launch so `Transaction.updates` —
    /// renewals, refunds, Ask to Buy approvals, purchases on another device —
    /// is listened to from the first frame, as Apple requires.
    @StateObject private var store = StoreService()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(session)
                .environmentObject(store)
                .environmentObject(session.entitlements)
                .aneesRightToLeft()
                .task {
                    store.start(backend: session.api) { [weak session] in
                        session?.parent.flatMap { UUID(uuidString: $0.id) }
                    }
                }
                .onChange(of: session.parent?.id) { _, parentId in
                    // Transactions that arrived while signed out could not be
                    // attributed; now they can.
                    guard parentId != nil else { return }
                    Task { await store.processUnfinished() }
                }
        }
    }
}
