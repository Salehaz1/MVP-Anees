import SwiftUI

struct ForgotPasswordView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: ForgotPasswordViewModel

    init(session: AppSession) {
        _model = StateObject(wrappedValue: ForgotPasswordViewModel(session: session))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                SheetHeader(
                    title: "نسيت كلمة المرور؟",
                    subtitle: "أدخل بريدك الإلكتروني وسنرسل لك رابط إعادة التعيين"
                ) { dismiss() }

                if model.didSend {
                    FormBanner(
                        message: "إذا كان هذا البريد مسجّلًا لدينا، فقد أرسلنا إليه رابط إعادة التعيين. تحقق من بريدك.",
                        kind: .success
                    )

                    Button("العودة لتسجيل الدخول") { dismiss() }
                        .buttonStyle(.appPrimary)
                } else {
                    AppTextField(
                        placeholder: "البريد الإلكتروني",
                        icon: "envelope",
                        text: $model.email,
                        kind: .email,
                        errorMessage: model.error(for: "email")
                    )

                    if let formError = model.formError {
                        FormBanner(message: formError, kind: .error)
                    }

                    Button {
                        Task { await model.send() }
                    } label: {
                        SubmitLabel(title: "إرسال الرابط", isLoading: model.isSubmitting)
                    }
                    .buttonStyle(.appPrimary)
                    .disabled(model.isSubmitting)
                }
            }
            .padding(AppSpacing.screenMargin)
        }
        .background(AppColors.background)
        .scrollDismissesKeyboard(.interactively)
    }
}
