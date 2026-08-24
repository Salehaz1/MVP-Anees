import SwiftUI

/// Placeholder root view. Replaced by the real onboarding/navigation flow in
/// Phase 4; for now it exists to prove the design system renders end to end.
struct ContentView: View {
    var body: some View {
        VStack(spacing: AppSpacing.sm) {
            Text("أنيس")
                .font(AppTypography.display)
                .foregroundStyle(AppColors.coral)

            Text("تعلم العربية .. ممتع وسهل")
                .font(AppTypography.body)
                .foregroundStyle(AppColors.inkSoft)
        }
        .padding(AppSpacing.screenMargin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.background)
    }
}

#Preview {
    ContentView().aneesRightToLeft()
}
