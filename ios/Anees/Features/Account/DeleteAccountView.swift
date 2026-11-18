import SwiftUI

/// حذف الحساب — inside the parent-gated subscription flow.
///
/// Three steps on one screen: what will be deleted (and, when Apple still
/// bills a subscription, that it must be cancelled in the App Store), then
/// the typed word and the account password, then the result.
struct DeleteAccountView: View {
    @StateObject private var model: DeleteAccountViewModel
    @State private var isShowingManage = false
    @Environment(\.dismiss) private var dismiss

    init(context: AccountDeletionContext) {
        _model = StateObject(wrappedValue: DeleteAccountViewModel(context: context))
    }

    /// For tests and screenshots: a model already in a given state.
    init(model: DeleteAccountViewModel) {
        _model = StateObject(wrappedValue: model)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                switch model.step {
                case .explain:
                    explanation
                case .confirm:
                    confirmation
                case .deleted(let stillBilling):
                    deleted(stillBilling: stillBilling)
                }
            }
            .padding(AppSpacing.screenMargin)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppColors.background)
        .navigationTitle("حذف الحساب")
        .navigationBarTitleDisplayModeInline()
        .navigationBarBackButtonHidden(model.isDeleting || isDeleted)
        .interactiveDismissDisabled(model.isDeleting || isDeleted)
        .manageSubscriptions(isPresented: $isShowingManage) {}
        .task {
            if case .loading = model.preview { await model.load() }
        }
        .onDisappear {
            // Swiped away after the deletion: still leave for sign-in.
            if isDeleted { model.finish() }
        }
        .aneesRightToLeft()
    }

    private var isDeleted: Bool {
        if case .deleted = model.step { return true }
        return false
    }

    // MARK: - Step 1

    @ViewBuilder
    private var explanation: some View {
        header(title: "حذف الحساب نهائيًا", subtitle: "قبل أن تتابع، اقرأ ما سيحدث لبيانات أسرتك.")

        switch model.preview {
        case .loading:
            ActivityLoading(message: "نجهّز تفاصيل حسابك…")
        case .failed(let message):
            FormBanner(message: message, kind: .error)
            Button("حاول مرة أخرى") { Task { await model.load() } }
                .buttonStyle(.appPrimary)
        case .loaded:
            whatIsDeleted
            FormBanner(message: "لا يمكن التراجع عن الحذف، ولا يمكن استعادة أي بيانات بعده.", kind: .error)
            if let warning = model.billingWarning {
                subscriptionWarning(warning)
            }
            VStack(spacing: AppSpacing.sm) {
                Button("متابعة") { model.continueToConfirmation() }
                    .buttonStyle(.appPrimary(isEnabled: model.canContinue))
                    .disabled(!model.canContinue)
                Button("إلغاء") { dismiss() }
                    .buttonStyle(.appTertiary)
            }
        }
    }

    private var whatIsDeleted: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            Text("سيُحذف نهائيًا")
                .font(AppTypography.bodyEmphasis)
                .foregroundStyle(AppColors.ink)
            deletedRow("person.crop.circle", "حسابك وبريدك الإلكتروني")
            deletedRow("person.2", DeleteAccountCopy.childrenLine(model.childNames))
            deletedRow("star", "التقدم والنقاط والإنجازات والقصص وكل ما أنجزه الأطفال")
            deletedRow("sparkles", "رصيد أنيس وسجلّه")
            deletedRow("creditcard", "ربط اشتراكك في App Store بهذا الحساب")
            deletedRow("iphone", "ما يحفظه التطبيق عن أسرتك على هذا الجهاز")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(padding: AppSpacing.md)
    }

    private func deletedRow(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AppSpacing.sm) {
            Image(systemName: icon)
                .font(AppTypography.icon(.small))
                .foregroundStyle(AppColors.error)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(text)
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func subscriptionWarning(_ warning: DeleteAccountViewModel.BillingWarning) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            Label("الاشتراك لن يُلغى تلقائيًا", systemImage: "exclamationmark.triangle.fill")
                .font(AppTypography.bodyEmphasis)
                .foregroundStyle(AppColors.ink)
            Text(DeleteAccountCopy.billingLine(warning))
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(DeleteAccountCopy.billingConsequence)
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.ink)
                .fixedSize(horizontal: false, vertical: true)
            Button("إدارة الاشتراك في App Store") { isShowingManage = true }
                .buttonStyle(.appSecondary)
            Toggle(isOn: $model.acknowledgedSubscription) {
                Text("فهمتُ أن عليّ إلغاء الاشتراك من App Store")
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .tint(AppColors.teal)
            .frame(minHeight: AppSpacing.minTouchTarget)
        }
        .padding(AppSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.md, style: .continuous)
                .fill(AppColors.warningSoft)
        )
    }

    // MARK: - Step 2

    @ViewBuilder
    private var confirmation: some View {
        header(title: "تأكيد الحذف", subtitle: "خطوتان أخيرتان لحماية حسابك من الحذف بالخطأ.")

        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            Text("للتأكيد، اكتب كلمة «\(DeleteAccountViewModel.confirmationWord)»")
                .font(AppTypography.bodyEmphasis)
                .foregroundStyle(AppColors.ink)
            AppTextField(
                placeholder: "اكتب الكلمة هنا",
                icon: "keyboard",
                text: $model.confirmation,
                kind: .confirmationWord
            )
        }

        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            Text("أدخل كلمة مرور حسابك")
                .font(AppTypography.bodyEmphasis)
                .foregroundStyle(AppColors.ink)
            AppTextField(
                placeholder: "كلمة المرور",
                icon: AppIcons.lock,
                text: $model.password,
                isSecure: true,
                kind: .password
            )
        }
        .disabled(model.isLocked)

        if let message = model.errorMessage {
            FormBanner(message: message, kind: .error)
        }

        VStack(spacing: AppSpacing.sm) {
            Button {
                Task { await model.delete() }
            } label: {
                SubmitLabel(title: model.outcomeUnknown ? "إعادة المحاولة" : "حذف الحساب نهائيًا",
                            isLoading: model.isDeleting)
            }
            .buttonStyle(.appDestructive(isEnabled: model.canDelete))
            .disabled(!model.canDelete)

            Button("رجوع") { model.backToExplanation() }
                .buttonStyle(.appTertiary)
                .disabled(model.isDeleting)
        }

        if model.isDeleting {
            Text("نحذف حسابك الآن. لا تغلق التطبيق.")
                .font(AppTypography.caption)
                .foregroundStyle(AppColors.inkSoft)
                .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Step 3

    @ViewBuilder
    private func deleted(stillBilling: Bool) -> some View {
        VStack(spacing: AppSpacing.md) {
            AneesOwl()
                .frame(width: 110, height: 120)
                .accessibilityHidden(true)
            Text("حُذف حسابك")
                .font(AppTypography.title)
                .foregroundStyle(AppColors.ink)
            Text("حذفنا حسابك وكل بيانات أسرتك من أنيس، ومسحنا ما كان محفوظًا عنها على هذا الجهاز. شكرًا لأنك كنت معنا.")
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.inkSoft)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, AppSpacing.lg)

        if stillBilling {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                Label("تذكير بالاشتراك", systemImage: "exclamationmark.triangle.fill")
                    .font(AppTypography.bodyEmphasis)
                    .foregroundStyle(AppColors.ink)
                Text("اشتراكك في App Store ما زال فعّالًا. ألغِه من App Store حتى لا تُحصَّل رسومه.")
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Button("إدارة الاشتراك في App Store") { isShowingManage = true }
                    .buttonStyle(.appSecondary)
            }
            .padding(AppSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: AppCornerRadius.md, style: .continuous)
                    .fill(AppColors.warningSoft)
            )
        }

        Button("العودة إلى تسجيل الدخول") { model.finish() }
            .buttonStyle(.appPrimary)
    }

    // MARK: - Pieces

    private func header(title: String, subtitle: String) -> some View {
        HStack(spacing: AppSpacing.md) {
            AneesOwl()
                .frame(width: 48, height: 52)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text(title)
                    .font(AppTypography.headline)
                    .foregroundStyle(AppColors.ink)
                Text(subtitle)
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}
