import SwiftUI

struct RegisterView: View {
    @EnvironmentObject private var environmentSession: AppSession
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: RegisterViewModel

    init(session: AppSession) {
        _model = StateObject(wrappedValue: RegisterViewModel(session: session))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                SheetHeader(
                    title: "إنشاء حساب",
                    subtitle: "لنبدأ رحلتنا مع أنيس"
                ) { dismiss() }

                if model.awaitingEmailConfirmation {
                    confirmationPending
                } else {
                    form
                }
            }
            .padding(AppSpacing.screenMargin)
        }
        .background(AppColors.background)
        .scrollDismissesKeyboard(.interactively)
    }

    private var confirmationPending: some View {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
            FormBanner(
                message: "أرسلنا رابط تأكيد إلى \(model.email). افتح الرابط لتفعيل الحساب، ثم عُد وسجّل الدخول.",
                kind: .success
            )

            Button("العودة لتسجيل الدخول") { dismiss() }
                .buttonStyle(.appPrimary)
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
                VStack(spacing: AppSpacing.md) {
                    AppTextField(
                        placeholder: "الاسم الكامل",
                        icon: "person",
                        text: $model.name,
                        kind: .personName,
                        errorMessage: model.error(for: "name")
                    )
                    AppTextField(
                        placeholder: "البريد الإلكتروني",
                        icon: "envelope",
                        text: $model.email,
                        kind: .email,
                        errorMessage: model.error(for: "email")
                    )
                    AppTextField(
                        placeholder: "كلمة المرور",
                        icon: AppIcons.lock,
                        text: $model.password,
                        isSecure: true,
                        kind: .newPassword,
                        errorMessage: model.error(for: "password")
                    )
                    AppTextField(
                        placeholder: "تأكيد كلمة المرور",
                        icon: AppIcons.lock,
                        text: $model.confirmation,
                        isSecure: true,
                        kind: .newPassword,
                        errorMessage: model.error(for: "confirmation")
                    )
                }

                if let formError = model.formError {
                    FormBanner(message: formError, kind: .error)
                }

                Button {
                    Task { await model.register() }
                } label: {
                    SubmitLabel(title: "إنشاء حساب", isLoading: model.isSubmitting)
                }
                .buttonStyle(.appPrimary)
                .disabled(model.isSubmitting)

                HStack(spacing: AppSpacing.xs) {
                    Text("لدي حساب؟")
                        .font(AppTypography.callout)
                        .foregroundStyle(AppColors.inkSoft)
                    Button("تسجيل الدخول") { dismiss() }
                        .font(AppTypography.bodyEmphasis)
                        .foregroundStyle(AppColors.teal)
                }
                .frame(maxWidth: .infinity)
        }
    }
}
