import SwiftUI

/// Avatar grid.
///
/// A grid rather than a horizontal carousel: every option is visible at once, so a
/// child does not have to discover that scrolling reveals more, and a parent can
/// hand the phone over without explaining the interaction.
struct AvatarPicker: View {
    @Binding var selection: Avatar

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: AppSpacing.md),
        count: 4
    )

    var body: some View {
        VStack(spacing: AppSpacing.lg) {
            AvatarView(avatar: selection, size: 120)
                .accessibilityHidden(true)

            Text(selection.name)
                .font(AppTypography.headline)
                .foregroundStyle(AppColors.ink)

            LazyVGrid(columns: columns, spacing: AppSpacing.md) {
                ForEach(Avatar.allCases) { avatar in
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) {
                            selection = avatar
                        }
                    } label: {
                        AvatarView(
                            avatar: avatar,
                            size: 64,
                            isSelected: avatar == selection
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}
