import SwiftUI

/// Seven bars: the last seven days, by time spent.
///
/// Drawn by hand, like the older dashboard's chart: it is seven capsules and a
/// row of labels, and Swift Charts would need its own right-to-left handling
/// for an axis this does not have.
///
/// The order is the order of an `HStack`, so it follows the reading direction
/// without being told to: in Arabic the oldest day is on the right and today
/// is on the left, the way a week is read.
///
/// A day with time but no finished activity is drawn paler. The child opened
/// something and left; that is not the same as a day of practice, and the
/// chart should not say it is.
struct WeekChart: View {
    let week: WeekSummary
    /// The parent's view prints the minutes over each bar. The child's does
    /// not — the shape of the week is the message there.
    var showsMinutes: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasGrown = false

    private static let barHeight: CGFloat = 96

    var body: some View {
        HStack(alignment: .bottom, spacing: AppSpacing.sm) {
            ForEach(week.days) { day in
                column(day)
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            withAnimation(reduceMotion ? nil : AppMotion.value.delay(0.1)) {
                hasGrown = true
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("نشاط الأسبوع"))
        .accessibilityValue(Text(week.parentLine))
    }

    private func column(_ day: WeekSummary.Day) -> some View {
        VStack(spacing: AppSpacing.xs) {
            if showsMinutes {
                Text(day.minutes > 0 ? day.minutes.arabicCount : " ")
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.inkSoft)
            }

            ZStack(alignment: .bottom) {
                Capsule()
                    .fill(AppColors.backgroundAlt)
                    .frame(height: Self.barHeight)

                if day.minutes > 0 {
                    Capsule()
                        .fill(day.isActive ? AppColors.teal : AppColors.turquoise.opacity(0.45))
                        // Never shorter than it is wide, so a one-minute day
                        // is a dot rather than nothing.
                        .frame(height: hasGrown
                               ? max(Self.barHeight * day.height, 14)
                               : 14)
                }
            }
            .frame(maxWidth: 28)

            Text(day.label)
                .font(day.isToday ? AppTypography.caption.weight(.bold) : AppTypography.caption)
                .foregroundStyle(day.isToday ? AppColors.coral : AppColors.inkSoft)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity)
    }
}
