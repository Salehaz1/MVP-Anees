import SwiftUI

/// Three-step profile creation: details → avatar → level.
struct CreateChildProfileView: View {
    @EnvironmentObject private var session: AppSession
    @EnvironmentObject private var entitlements: EntitlementStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var model: CreateChildProfileViewModel

    init(session: AppSession, isFirstChild: Bool) {
        _model = StateObject(wrappedValue: CreateChildProfileViewModel(
            session: session,
            isFirstChild: isFirstChild
        ))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
            toolbar
            AppProgressBar(progress: model.progress)

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text(model.step.title)
                    .font(AppTypography.title)
                    .foregroundStyle(AppColors.ink)
                Text(model.step.subtitle)
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ScrollView {
                stepContent
                    .padding(.bottom, AppSpacing.md)
            }
            .scrollDismissesKeyboard(.interactively)

            // The family is at its plan's limit: say so before the child is
            // added, rather than after. The database creates them paused.
            if entitlements.newChildWillBePaused, let limit = entitlements.maxActiveChildren {
                FormBanner(
                    message: "اكتمل عدد الأطفال النشطين في خطتك: \(SubscriptionCopy.childrenLimit(limit)). سيُضاف هذا الطفل متوقفًا حتى يختار وليّ الأمر الأطفال النشطين.",
                    kind: .info
                )
            }

            if let formError = model.formError {
                FormBanner(message: formError, kind: .error)
            }

            Button {
                Task {
                    if model.isLastStep {
                        await model.finish()
                    } else {
                        withAnimation(reduceMotion ? nil : AppMotion.transition) { _ = model.advance() }
                    }
                }
            } label: {
                SubmitLabel(
                    title: model.isLastStep ? "ابدأ التعلم" : "التالي",
                    isLoading: model.isSubmitting
                )
            }
            .buttonStyle(.appPrimary)
            .disabled(model.isSubmitting)
        }
        .padding(AppSpacing.screenMargin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(AppColors.background)
    }

    @ViewBuilder
    private var stepContent: some View {
        switch model.step {
        case .details: detailsStep
        case .avatar:  AvatarPicker(selection: $model.draft.avatar)
        case .level:   LevelPicker(selection: $model.draft.level)
        }
    }

    private var toolbar: some View {
        HStack {
            if model.step != .details {
                Button {
                    withAnimation(reduceMotion ? nil : AppMotion.transition) { model.goBack() }
                } label: {
                    Image(systemName: AppIcons.back)
                }
                .buttonStyle(.appIcon(tint: AppColors.inkSoft))
                .accessibilityLabel(Text("السابق"))
            } else if !model.isFirstChild {
                Button { dismiss() } label: {
                    Image(systemName: AppIcons.close)
                }
                .buttonStyle(.appIcon(tint: AppColors.inkSoft))
                .accessibilityLabel(Text("إغلاق"))
            }
            Spacer()
        }
    }

    private var detailsStep: some View {
        VStack(spacing: AppSpacing.md) {
            AppTextField(
                placeholder: "اسم الطفل",
                icon: "person",
                text: $model.draft.name,
                errorMessage: model.error(for: "name")
            )

            AgeStepper(age: $model.draft.age, errorMessage: model.error(for: "age"))
        }
    }
}

/// Age selector.
///
/// A stepper rather than a text field: the range is 6–11, so typing invites
/// invalid input the form then has to reject. Buttons make the valid range obvious
/// and unenterable-wrong.
private struct AgeStepper: View {
    @Binding var age: Int
    var errorMessage: String?

    private let range = NewChildDraft.ageRange

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            HStack {
                Text("العمر")
                    .font(AppTypography.body)
                    .foregroundStyle(AppColors.ink)

                Spacer()

                HStack(spacing: AppSpacing.md) {
                    stepButton(symbol: "minus", enabled: age > range.lowerBound) {
                        age -= 1
                    }

                    Text("\(age.arabicCount)")
                        .font(AppTypography.numeral)
                        .foregroundStyle(AppColors.ink)
                        .frame(minWidth: 44)
                        .accessibilityLabel(Text("العمر \(age.arabicCount) سنوات"))

                    stepButton(symbol: "plus", enabled: age < range.upperBound) {
                        age += 1
                    }
                }
            }
            .padding(.horizontal, AppSpacing.md)
            .frame(minHeight: AppSpacing.minTouchTarget)
            .background(
                RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                    .fill(AppColors.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                    .strokeBorder(errorMessage == nil ? AppColors.border : AppColors.error, lineWidth: 1.5)
            )

            if let errorMessage {
                Text(errorMessage)
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.error)
            }
        }
    }

    private func stepButton(
        symbol: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(AppTypography.icon(.medium, weight: .bold))
                .foregroundStyle(enabled ? AppColors.coral : AppColors.inkFaint)
                // The visible circle stays 36pt so the stepper does not
                // dominate the row, but the *tappable* area is padded out to
                // the 44pt floor. A 36pt target is below Apple's minimum and
                // well below the 56pt this project set for children, who have
                // less precise aim than the guideline assumes.
                .frame(width: 36, height: 36)
                .background(Circle().fill(enabled ? AppColors.coralSoft : AppColors.backgroundAlt))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(Text(symbol == "plus" ? "زيادة العمر" : "إنقاص العمر"))
    }
}
