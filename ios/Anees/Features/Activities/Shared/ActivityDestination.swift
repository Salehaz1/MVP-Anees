import SwiftUI

/// Routes a learning module to its screen.
///
/// One place so `HomeView` does not carry a six-way switch, and so a module
/// added later cannot be wired into the grid while quietly having no
/// destination — the compiler requires a case here.
struct ActivityDestination: View {
    let module: LearningModule
    let api: AneesAPI
    let childId: String

    @EnvironmentObject private var entitlements: EntitlementStore

    var body: some View {
        // Not in the family's plan, or the child is paused: the child-facing
        // locked screen — one button, for a parent. The server refuses these
        // requests anyway; this says so before the child starts.
        if let block = entitlements.availability(of: module, childId: childId).block {
            ActivityScaffold(module: module) {
                ParentHelpView(block: block, module: module)
            }
        } else {
            activity
        }
    }

    @ViewBuilder
    private var activity: some View {
        switch module {
        case .writing:
            WritingView(api: api, childId: childId)
        case .reading:
            ReadingView(api: api, childId: childId)
        case .pronunciation:
            PronunciationView(api: api, childId: childId)
        case .handwriting:
            HandwritingView(api: api, childId: childId)
        case .story:
            StoryCreateView(api: api, childId: childId)
        case .game:
            GameView(api: api, childId: childId)
        case .voiceBuddy:
            // Not in `LearningModule.available`, so the grid never reaches it.
            // Handled rather than crashed on: an exhaustive switch is the point
            // of this type.
            ActivityScaffold(module: .voiceBuddy) {
                ActivityEmpty(
                    symbol: "🎙️",
                    title: "قريبًا",
                    message: "صديقك الصوتي في الطريق"
                )
            }
        }
    }
}
