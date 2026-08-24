import SwiftUI

@main
struct AneesApp: App {
    /// Composition root.
    ///
    /// `MockAuthService` is swapped for the Supabase-backed implementation in
    /// Phase 5. Nothing below this line knows which one it is — views depend on
    /// the `AuthService` protocol, so the change is confined to this file.
    @StateObject private var session = AppSession(auth: MockAuthService())

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(session)
                .aneesRightToLeft()
        }
    }
}
