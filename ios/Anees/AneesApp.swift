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

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(session)
                .aneesRightToLeft()
        }
    }
}
