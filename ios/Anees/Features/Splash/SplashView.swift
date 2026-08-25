import SwiftUI

/// Launch screen shown while the persisted session is restored.
///
/// The mascot scales in once and settles. Nothing loops — a spinner that outlives
/// its task teaches users the app is slow, and session restore is usually a single
/// frame.
struct SplashView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasAppeared = false

    var body: some View {
        VStack(spacing: AppSpacing.md) {
            Spacer()

            Text("🦉")
                .font(AppTypography.emoji(.splash))
                .scaleEffect(hasAppeared ? 1 : 0.7)
                .opacity(hasAppeared ? 1 : 0)

            Text("أنيس")
                .font(AppTypography.display)
                .foregroundStyle(AppColors.coral)

            Text("تعلم العربية .. ممتع وسهل")
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.teal)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.background)
        .opacity(hasAppeared ? 1 : 0)
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.7)) {
                hasAppeared = true
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("أنيس. تعلم العربية، ممتع وسهل"))
    }
}
