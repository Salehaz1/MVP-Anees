import SwiftUI

/// Routes to the right screen for the current session phase.
///
/// Every transition in the onboarding journey is a consequence of
/// `AppSession.phase` changing, so the flow lives in one `switch` rather than
/// being spread across views that push each other. Restoring a session on launch
/// lands directly in the right place without replaying the journey.
struct RootView: View {
    @EnvironmentObject private var session: AppSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch session.phase {
            case .launching:
                SplashView()

            case .onboarding:
                OnboardingView()

            case .unauthenticated:
                LoginView(session: session)

            case .needsChildProfile:
                CreateChildProfileView(session: session, isFirstChild: true)

            case .selectingChild:
                ChildSelectionView()

            case .active(let child):
                HomeView(child: child)
            }
        }
        .appAnimation(AppMotion.transition, value: session.phase, reduceMotion: reduceMotion)
        .task {
            await session.restore()
        }
    }
}
