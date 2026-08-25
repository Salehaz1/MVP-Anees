import SwiftUI

/// First-run introduction to Anees.
///
/// Three pages, then the account choice. Kept short deliberately: the audience for
/// this screen is a parent setting the app up, and every extra page is a chance to
/// abandon setup before a child ever sees the product.
struct OnboardingView: View {
    @EnvironmentObject private var session: AppSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = 0

    private let pages = OnboardingPage.all

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                ForEach(Array(pages.enumerated()), id: \.offset) { index, item in
                    OnboardingPageView(page: item).tag(index)
                }
            }
            .pagedStyle()

            PageDots(count: pages.count, current: page)
                .padding(.bottom, AppSpacing.lg)

            VStack(spacing: AppSpacing.sm) {
                Button(isLastPage ? "ابدأ الآن" : "التالي") {
                    advance()
                }
                .buttonStyle(.appPrimary)

                // Labelled for what it does, not for who taps it. "لدي حساب"
                // described the user rather than the destination, and sits next
                // to a primary button that reaches the same login screen — so a
                // returning parent had no way to tell the two apart.
                Button("تسجيل الدخول") {
                    session.completeOnboarding()
                }
                .buttonStyle(.appTertiary)
            }
            .padding(.horizontal, AppSpacing.screenMargin)
            .padding(.bottom, AppSpacing.lg)
        }
        .background(AppColors.background)
    }

    private var isLastPage: Bool { page == pages.count - 1 }

    private func advance() {
        if isLastPage {
            session.completeOnboarding()
        } else {
            withAnimation(reduceMotion ? nil : AppMotion.transition) { page += 1 }
        }
    }
}

struct OnboardingPage: Identifiable {
    let id = UUID()
    let symbol: String
    let title: String
    let body: String
    let tint: Color

    static let all: [OnboardingPage] = [
        OnboardingPage(
            symbol: "🦉",
            title: "أهلاً بك في أنيس",
            body: "رفيقك في تعلم العربية — القراءة والكتابة والنطق والخط، كلها في مكان واحد.",
            tint: AppColors.coralSoft
        ),
        OnboardingPage(
            symbol: "✨",
            title: "تعلّم على مقاسك",
            body: "قصص وأسئلة وألعاب تتغير حسب عمر طفلك ومستواه، فلا تكون سهلة مملة ولا صعبة محبطة.",
            tint: AppColors.tealSoft
        ),
        OnboardingPage(
            symbol: "📊",
            title: "تابع كل خطوة",
            body: "لوحة الأهل تريك تقدّم طفلك الحقيقي — ما أتقنه، وما يحتاج تمرينًا أكثر.",
            tint: AppColors.amberSoft
        )
    ]
}

private struct OnboardingPageView: View {
    let page: OnboardingPage

    var body: some View {
        VStack(spacing: AppSpacing.lg) {
            Spacer()

            Text(page.symbol)
                .font(AppTypography.emoji(.hero))
                .frame(width: 180, height: 180)
                .background(Circle().fill(page.tint))

            VStack(spacing: AppSpacing.sm) {
                Text(page.title)
                    .font(AppTypography.title)
                    .foregroundStyle(AppColors.ink)
                    .multilineTextAlignment(.center)

                Text(page.body)
                    .font(AppTypography.body)
                    .foregroundStyle(AppColors.inkSoft)
                    .multilineTextAlignment(.center)
                    .lineSpacing(AppTypography.lineSpacing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, AppSpacing.lg)

            Spacer()
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(page.title). \(page.body)"))
    }
}

private extension View {
    /// `.page` tab style exists only on iOS.
    ///
    /// The guard is for `scripts/typecheck-ios.sh`, which compiles against the
    /// macOS SDK because Command Line Tools cannot target iOS. Without it the
    /// whole script fails and stops catching real errors elsewhere. Any iOS-only
    /// API needs the same treatment — see docs/rtl.md on verification limits.
    func pagedStyle() -> some View {
        #if os(iOS)
        return tabViewStyle(.page(indexDisplayMode: .never))
        #else
        return self
        #endif
    }
}

/// Page indicator.
///
/// Ordered leading-to-trailing so the filled dot advances rightward-to-leftward in
/// Arabic, matching the direction the pages themselves move.
private struct PageDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(index == current ? AppColors.coral : AppColors.border)
                    .frame(width: index == current ? 22 : 8, height: 8)
                    .animation(AppMotion.settle, value: current)
            }
        }
        .accessibilityHidden(true)
    }
}
