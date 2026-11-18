import SwiftUI

/// The whole of 🎮 مجموعة الألعاب, as one view.
///
/// This exists so attaching the section to the app costs the home screen a
/// single line. The card, the presentation state, the cover, and the progress
/// object all live in here, which means `HomeView` gains no `@State`, no sheet
/// binding, and no knowledge of what a `MiniGame` is — and removing the section
/// again would be deleting one line and one folder.
///
///     GamesEntry(childId: child.id)
///
/// Drop it anywhere a full-width card fits. It takes the child's id because the
/// stars it shows are that child's and nobody else's.
struct GamesEntry: View {
    @StateObject private var progress: GamesProgress
    @State private var isOpen = false

    init(childId: String) {
        _progress = StateObject(wrappedValue: GamesProgress(childId: childId))
    }

    var body: some View {
        GamesEntryCard(
            starsEarned: progress.totalStars,
            starsPossible: progress.possibleStars
        ) {
            GamesFeedback.play(.tap)
            isOpen = true
        }
        .gamesCover(isPresented: $isOpen) {
            GamesHubView(progress: progress)
                // Re-applied rather than assumed. The section is presented in a
                // new window scene, and its RTL is the one thing that must not
                // depend on inheritance working the way it does today.
                .aneesRightToLeft()
        }
    }
}

/// The card on the home screen that opens the section.
///
/// Deliberately not a sixth `ActivityCard`. The five activity tiles are the
/// graded work — each opens one exercise the backend marks — and a games section
/// is a different promise. A full-width band says that without a label having
/// to: it reads as a door into a place rather than as one more thing to do.
struct GamesEntryCard: View {
    /// Stars already earned. Shown only once there are some — a zero on a card a
    /// child has never opened reads as a bad mark rather than as an invitation.
    var starsEarned: Int = 0
    var starsPossible: Int = MiniGame.allCases.count * 3
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: AppSpacing.md) {
                Text("🎮")
                    .font(GamesTypography.hubEmoji)
                    .frame(width: 60, height: 60)
                    .background(Circle().fill(AppColors.surface.opacity(0.7)))

                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    Text("مجموعة الألعاب")
                        .font(AppTypography.headline)
                        .foregroundStyle(AppColors.ink)

                    Text(subtitle)
                        .font(AppTypography.caption)
                        .foregroundStyle(AppColors.inkSoft)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                // Semantic, not visual: `AppIcons.next` is `chevron.forward`,
                // which points left in Arabic without this view knowing that.
                Image(systemName: AppIcons.next)
                    .font(AppTypography.icon(.control))
                    .foregroundStyle(GamesPalette.hubAccent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 92)
        }
        .buttonStyle(TileButtonStyle(fill: GamesPalette.hubFill))
        .accessibilityLabel(Text("مجموعة الألعاب. \(subtitle)"))
        .accessibilityHint(Text("افتح قسم الألعاب"))
    }

    private var subtitle: String {
        starsEarned > 0
            ? "\(starsEarned.arabicCount) من \(starsPossible.arabicCount) نجمة · تابع اللعب"
            : "ست ألعاب تعليمية: الحروف، الكلمات، والحركات"
    }
}
