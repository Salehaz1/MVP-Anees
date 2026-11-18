import SwiftUI

/// The child's progress through their level, as one quiet row under the orbit.
///
/// Carries everything the old coral streak card did — the percentage, the bar,
/// the streak, and what is left — in white rather than coral. The orbit is the
/// loudest thing on the screen now, and a second block of saturated colour
/// directly beneath it competed with the thing the child is meant to touch.
struct LearningProgressCard: View {
    /// 0...1
    let progress: Double
    let streakDays: Int
    let remainingText: String

    var body: some View {
        HStack(spacing: AppSpacing.md) {
            Text(progress.arabicPercent)
                .font(AppTypography.numeral)
                .foregroundStyle(AppColors.ink)

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                HStack(spacing: AppSpacing.xs) {
                    Text("تقدم التعلم")
                        .font(AppTypography.caption.weight(.semibold))
                        .foregroundStyle(AppColors.inkSoft)

                    Spacer(minLength: AppSpacing.sm)

                    // No streak, no flame. "0 أيام متتالية" on a child's first
                    // morning reads as a mark against them.
                    if streakDays > 0 {
                        Image(systemName: AppIcons.streak)
                            .font(AppTypography.icon(.small))
                            .foregroundStyle(AppColors.coral)
                        Text(streakDays.arabicConsecutiveDays)
                            .font(AppTypography.caption)
                            .foregroundStyle(AppColors.inkSoft)
                    }
                }

                AppProgressBar(progress: progress, tint: AppColors.success)

                Text(remainingText)
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.inkSoft)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Image(systemName: AppIcons.achievements)
                .font(AppTypography.icon(.feature))
                .foregroundStyle(AppColors.amber)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(padding: AppSpacing.md)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("تقدم التعلم"))
        .accessibilityValue(Text(accessibilitySummary))
    }

    private var accessibilitySummary: String {
        let percent = "\(Int(min(max(progress, 0), 1) * 100)) بالمئة"
        let streak = streakDays > 0 ? "، \(streakDays.arabicConsecutiveDays)" : ""
        return "\(percent)\(streak). \(remainingText)"
    }
}

#Preview {
    VStack(spacing: AppSpacing.md) {
        LearningProgressCard(
            progress: 0.65, streakDays: 7,
            remainingText: "4 دروس متبقية لإكمال مستواك 🎯"
        )
        LearningProgressCard(
            progress: 0, streakDays: 0,
            remainingText: "10 دروس متبقية لإكمال مستواك 🎯"
        )
    }
    .padding(AppSpacing.screenMargin)
    .background(AppColors.background)
    .aneesRightToLeft()
}
