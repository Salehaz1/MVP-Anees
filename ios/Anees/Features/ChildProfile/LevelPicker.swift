import SwiftUI

/// Learning level selector.
///
/// Each option states what the content will actually look like at that level
/// rather than only naming it — a parent choosing for a 7-year-old needs to know
/// what "متوسط" means in practice. The age hint is guidance, not a constraint.
struct LevelPicker: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selection: LearningLevel

    var body: some View {
        VStack(spacing: AppSpacing.md) {
            ForEach(LearningLevel.allCases) { level in
                Button {
                    withAnimation(reduceMotion ? nil : AppMotion.settle) {
                        selection = level
                    }
                } label: {
                    LevelRow(level: level, isSelected: level == selection)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct LevelRow: View {
    let level: LearningLevel
    let isSelected: Bool

    var body: some View {
        HStack(spacing: AppSpacing.md) {
            Image(systemName: level.icon)
                .font(AppTypography.icon(.control))
                .foregroundStyle(level.accent)
                .frame(width: 48, height: 48)
                .background(Circle().fill(level.accent.opacity(0.15)))

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                HStack(spacing: AppSpacing.sm) {
                    Text(level.title)
                        .font(AppTypography.bodyEmphasis)
                        .foregroundStyle(AppColors.ink)
                    AppBadge(text: level.ageHint)
                }
                Text(level.summary)
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(AppTypography.icon(.control, weight: .regular))
                .foregroundStyle(isSelected ? AppColors.coral : AppColors.border)
        }
        .padding(AppSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.lg, style: .continuous)
                .fill(AppColors.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppCornerRadius.lg, style: .continuous)
                .strokeBorder(isSelected ? AppColors.coral : AppColors.border, lineWidth: 2)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(level.title). \(level.summary)"))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
