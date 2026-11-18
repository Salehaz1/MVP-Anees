import SwiftUI

/// Common chrome for an activity screen: title, close, and the shared
/// loading / error / retry presentation.
///
/// Written once so the six screens present a failure identically. A child who
/// learns what a retry button looks like in one activity should find the same
/// thing in the next.
struct ActivityScaffold<Content: View>: View {
    let module: LearningModule
    var subtitle: String?
    let content: Content

    @Environment(\.dismiss) private var dismiss

    init(
        module: LearningModule,
        subtitle: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.module = module
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            ScrollView {
                content
                    .padding(.horizontal, AppSpacing.screenMargin)
                    .padding(.bottom, AppSpacing.xl)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(AppColors.background)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: AppSpacing.md) {
            Button { dismiss() } label: { Image(systemName: AppIcons.close) }
                .buttonStyle(.appIcon(tint: AppColors.inkSoft))
                .accessibilityLabel(Text("إغلاق"))

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text(module.title)
                    .font(AppTypography.headline)
                    .foregroundStyle(AppColors.ink)
                Text(subtitle ?? module.subtitle)
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.inkSoft)
            }

            Spacer(minLength: 0)

            Image(systemName: module.icon)
                .font(AppTypography.icon(.control))
                .foregroundStyle(module.accent)
                .frame(width: 44, height: 44)
                .background(Circle().fill(module.fill))
        }
        .padding(.horizontal, AppSpacing.screenMargin)
        .padding(.vertical, AppSpacing.md)
    }
}

/// The busy state, with a line saying what is happening.
///
/// Generation takes seconds — two model calls for a story. A bare spinner over
/// that long reads as a hang; naming the work makes the wait legible.
struct ActivityLoading: View {
    let message: String

    var body: some View {
        VStack(spacing: AppSpacing.md) {
            Spacer(minLength: AppSpacing.xl)
            ProgressView().tint(AppColors.coral)
            Text(message)
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.inkSoft)
                .multilineTextAlignment(.center)
            Spacer(minLength: AppSpacing.xl)
        }
        .frame(maxWidth: .infinity)
    }
}

/// A failure, with a retry only when retrying could plausibly work.
///
/// Offering "try again" on a 422 teaches a child that the button does nothing.
struct ActivityError: View {
    let failure: ActivityFailure
    let onRetry: () -> Void

    var body: some View {
        if let block = failure.block {
            // The plan, a pause or a quota — not a fault. Only a parent can
            // change it, and the child is told so without prices or credits.
            ParentHelpView(block: block, style: .card)
                .padding(.top, AppSpacing.lg)
        } else {
            retryable
        }
    }

    private var retryable: some View {
        VStack(spacing: AppSpacing.md) {
            FormBanner(message: failure.message, kind: .error)

            if failure.canRetry {
                Button("حاول مرة أخرى", action: onRetry)
                    .buttonStyle(.appPrimary)
            }
        }
        .padding(.top, AppSpacing.lg)
    }
}

/// Nothing to show yet, with the action that changes that.
///
/// An empty screen with no next step reads as broken.
struct ActivityEmpty: View {
    let symbol: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: AppSpacing.md) {
            Spacer(minLength: AppSpacing.xl)

            Text(symbol).font(AppTypography.emoji(.illustration))

            Text(title)
                .font(AppTypography.headline)
                .foregroundStyle(AppColors.ink)

            Text(message)
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.inkSoft)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.appPrimary)
                    .padding(.top, AppSpacing.sm)
            }

            Spacer(minLength: AppSpacing.xl)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, AppSpacing.md)
    }
}

/// The score ring shown when an activity finishes.
///
/// Colour follows the design-system rule that mistakes are not failure states:
/// a low score is amber, never red.
struct ScoreBadge: View {
    let score: Int
    var caption: String?

    private var tint: Color {
        if score >= 85 { return AppColors.success }
        if score >= 60 { return AppColors.teal }
        return AppColors.warning
    }

    var body: some View {
        VStack(spacing: AppSpacing.xs) {
            ZStack {
                Circle()
                    .stroke(AppColors.backgroundAlt, lineWidth: 10)
                Circle()
                    .trim(from: 0, to: CGFloat(min(max(score, 0), 100)) / 100)
                    .stroke(tint, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    // Starts the arc at the top and sweeps clockwise. Left
                    // alone, `trim` begins at 3 o'clock.
                    .rotationEffect(.degrees(-90))

                Text("\(score.arabicCount)%")
                    .font(AppTypography.numeral)
                    .foregroundStyle(AppColors.ink)
            }
            .frame(width: 108, height: 108)

            if let caption {
                Text(caption)
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.inkSoft)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("النتيجة \(score.arabicCount) بالمئة"))
    }
}
