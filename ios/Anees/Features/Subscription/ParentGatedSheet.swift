import SwiftUI

/// A sheet whose content opens only after the parent gate.
///
/// One sheet, two stages: the gate, then the content. A pass lasts as long as
/// this presentation — dismiss the sheet and the next presentation asks again —
/// which is what the subscription screens, purchases, restores and every link
/// out of the app require.
///
/// The question itself comes from `ParentGate`, shared with the dashboard's
/// parent view, so strengthening the gate changes it everywhere at once.
struct ParentGatedSheet<Content: View>: View {
    @ViewBuilder let content: () -> Content

    @State private var gate = ParentGate.random()
    @State private var hasPassed = false

    var body: some View {
        Group {
            if hasPassed {
                content()
                    .transition(.opacity)
            } else {
                ParentGateView(gate: gate) {
                    withAnimation(AppMotion.transition) { hasPassed = true }
                }
            }
        }
        .aneesRightToLeft()
    }
}
