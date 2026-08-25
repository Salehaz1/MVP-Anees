import SwiftUI

struct LoginView: View {
    @EnvironmentObject private var session: AppSession
    @StateObject private var model: LoginViewModel
    @State private var showRegister = false
    @State private var showForgotPassword = false

    init(session: AppSession) {
        _model = StateObject(wrappedValue: LoginViewModel(session: session))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                header

                VStack(spacing: AppSpacing.md) {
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
                        kind: .password,
                        errorMessage: model.error(for: "password")
                    )

                    HStack {
                        Button("نسيت كلمة المرور؟") { showForgotPassword = true }
                            .font(AppTypography.callout)
                            .foregroundStyle(AppColors.teal)
                        Spacer()
                    }
                }

                if let formError = model.formError {
                    FormBanner(message: formError, kind: .error)
                }
                if let info = model.infoMessage {
                    FormBanner(message: info, kind: .info)
                }

                Button {
                    Task { await model.signIn() }
                } label: {
                    SubmitLabel(title: "تسجيل الدخول", isLoading: model.isSubmitting)
                }
                .buttonStyle(.appPrimary)
                .disabled(model.isSubmitting)

                OrDivider()

                Button {
                    model.signInWithGoogle()
                } label: {
                    HStack(spacing: AppSpacing.sm) {
                        Text("G").font(AppTypography.button).foregroundStyle(AppColors.coral)
                        Text("الدخول باستخدام Google")
                    }
                }
                .buttonStyle(.appTertiary)

                HStack(spacing: AppSpacing.xs) {
                    Text("ليس لديك حساب؟")
                        .font(AppTypography.callout)
                        .foregroundStyle(AppColors.inkSoft)
                    Button("إنشاء حساب") { showRegister = true }
                        .font(AppTypography.bodyEmphasis)
                        .foregroundStyle(AppColors.teal)
                }
                .frame(maxWidth: .infinity)

                DemoCredentialsHint()
            }
            .padding(AppSpacing.screenMargin)
        }
        .background(AppColors.background)
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $showRegister) {
            RegisterView(session: session)
        }
        .sheet(isPresented: $showForgotPassword) {
            ForgotPasswordView(session: session)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text("مرحباً بك!")
                .font(AppTypography.title)
                .foregroundStyle(AppColors.ink)
            Text("سجل الدخول لمتابعة التعلم")
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.inkSoft)
        }
        .padding(.top, AppSpacing.lg)
    }
}

/// Development affordance: the seeded mock account.
///
/// Shown **only when the app is actually running on `MockAuthService`**. It used
/// to appear in every DEBUG build, including ones pointed at real Supabase —
/// where that account does not exist, so following the hint produced "البريد
/// الإلكتروني أو كلمة المرور غير صحيحة" during exactly the demo it was meant to
/// help with.
///
/// The banner beside it exists because mock auth and the real backend do not
/// compose: `MockAuthService` issues its own tokens, and the API rejects them
/// with 401. Signing in works and then every AI feature fails, which reads as a
/// broken app rather than a deliberate offline mode.
private struct DemoCredentialsHint: View {
    var body: some View {
        #if DEBUG
        if AppConfig.usesMockBackend {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    Text("حساب تجريبي")
                        .font(AppTypography.caption)
                        .foregroundStyle(AppColors.inkSoft)
                    Text(MockAuthService.demoEmail.forcedLTR)
                        .font(AppTypography.caption)
                    Text(MockAuthService.demoPassword.forcedLTR)
                        .font(AppTypography.caption)
                }

                Text("وضع تجريبي: الأنشطة التي تحتاج الخادم لن تعمل")
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.warning)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(AppSpacing.sm)
            .background(
                RoundedRectangle(cornerRadius: AppCornerRadius.md, style: .continuous)
                    .fill(AppColors.backgroundAlt)
            )
        }
        #endif
    }
}
