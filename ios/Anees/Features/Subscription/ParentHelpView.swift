import SwiftUI

/// What a child sees when only a parent can help: an activity the plan does
/// not include, a paused account, a used-up allowance, credits run out.
///
/// The owl, the activity, a gentle sentence — and one button, "لوليّ الأمر",
/// which opens the parent gate. No price, no purchase, no restore, no credit
/// count: all of that is behind the gate, whatever the app's App Store
/// category.
struct ParentHelpView: View {
    let block: AccessBlock
    var module: LearningModule?
    /// The full-screen version (an activity opened from the orbit) or the card
    /// an activity shows in place of an error.
    var style: Style = .screen

    enum Style { case screen, card }

    @EnvironmentObject private var session: AppSession
    @EnvironmentObject private var store: StoreService
    @EnvironmentObject private var entitlements: EntitlementStore
    @State private var isAskingParent = false

    var body: some View {
        VStack(spacing: AppSpacing.lg) {
            if style == .screen { Spacer(minLength: AppSpacing.md) }

            ZStack(alignment: .bottomTrailing) {
                AneesOwl()
                    .frame(width: style == .screen ? 120 : 84, height: style == .screen ? 132 : 92)
                Image(systemName: AppIcons.lock)
                    .font(AppTypography.icon(.small))
                    .foregroundStyle(AppColors.onBrand)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(AppColors.lockedAccent))
                    .overlay(Circle().strokeBorder(AppColors.surface, lineWidth: 2))
            }
            .accessibilityHidden(true)

            if let module {
                HStack(spacing: AppSpacing.sm) {
                    ModuleIllustration(module: module)
                        .frame(width: 32, height: 30)
                        .accessibilityHidden(true)
                    Text(module.title)
                        .font(AppTypography.headline)
                        .foregroundStyle(AppColors.ink)
                }
            }

            Text(block.message)
                .font(AppTypography.body)
                .foregroundStyle(AppColors.ink)
                .multilineTextAlignment(.center)
                .arabicText()
                .fixedSize(horizontal: false, vertical: true)

            Button {
                isAskingParent = true
            } label: {
                Label("لوليّ الأمر", systemImage: AppIcons.lock)
            }
            .buttonStyle(.appPrimary)
            .accessibilityHint(Text("يفتح سؤالًا لوليّ الأمر قبل المتابعة"))

            if style == .screen { Spacer(minLength: AppSpacing.md) }
        }
        .padding(style == .screen ? AppSpacing.screenMargin : AppSpacing.md)
        .frame(maxWidth: .infinity)
        .background {
            if style == .card {
                RoundedRectangle(cornerRadius: AppCornerRadius.lg, style: .continuous)
                    .fill(AppColors.surface)
            }
        }
        .sheet(isPresented: $isAskingParent, onDismiss: {
            Task { await entitlements.refresh() }
        }) {
            ParentGatedSheet {
                SubscriptionFlowView(api: session.api, store: store, start: block.parentDestination,
                                     account: session.accountDeletionContext(store: store))
            }
        }
    }
}
