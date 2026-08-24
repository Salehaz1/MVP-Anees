import SwiftUI

/// A living spec sheet for the Anees design system.
///
/// Not shipped in any user-facing flow — it exists so the whole visual language
/// can be reviewed on one canvas in an Xcode preview, and so a regression in a
/// shared token is obvious immediately.
struct DesignSystemGallery: View {
    @State private var email = ""
    @State private var password = ""
    @State private var selectedChip = 0
    @State private var selectedTab: AppTab = .home

    private let columns = [
        GridItem(.flexible(), spacing: AppSpacing.md),
        GridItem(.flexible(), spacing: AppSpacing.md)
    ]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.xl) {
                    colorSection
                    typeSection
                    buttonSection
                    formSection
                    moduleSection
                    statSection
                    answerSection
                }
                .padding(AppSpacing.screenMargin)
            }

            AppTabBar(selection: $selectedTab)
        }
        .background(AppColors.background)
        .environment(\.layoutDirection, .rightToLeft)
    }

    // MARK: - Sections

    private var colorSection: some View {
        section("الألوان") {
            swatchRow("Coral", AppColors.coral, AppColors.coralDeep, AppColors.coralSoft)
            swatchRow("Teal", AppColors.teal, AppColors.tealDeep, AppColors.tealSoft)
            swatchRow("Mint / Amber", AppColors.mint, AppColors.amber, AppColors.amberSoft)
            swatchRow("Semantic", AppColors.success, AppColors.warning, AppColors.error)
            swatchRow("Surfaces", AppColors.background, AppColors.backgroundAlt, AppColors.border)
        }
    }

    private var typeSection: some View {
        section("الخطوط") {
            Text("أنيس").font(AppTypography.display).foregroundStyle(AppColors.coral)
            Text("تعلم العربية .. ممتع وسهل")
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.teal)
            Text("عنوان الشاشة").font(AppTypography.title)
            Text("عنوان القسم").font(AppTypography.headline)
            Text("نص أساسي يقرأه الطفل بسهولة ووضوح، بمسافة أسطر تكفي للحركات.")
                .font(AppTypography.body)
                .lineSpacing(AppTypography.lineSpacing)
            Text("نص ثانوي أصغر")
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.inkSoft)
            Text("ب")
                .font(AppTypography.letterShowcase)
                .foregroundStyle(AppColors.coral)
        }
    }

    private var buttonSection: some View {
        section("الأزرار") {
            Button("ابدأ الآن") {}.buttonStyle(.appPrimary)
            Button("لدي حساب") {}.buttonStyle(.appTertiary)
            Button("استمع للمثال") {}.buttonStyle(.appSecondary)
            Button("غير متاح") {}.buttonStyle(.appPrimary(isEnabled: false)).disabled(true)

            HStack(spacing: AppSpacing.md) {
                Button { } label: { Image(systemName: AppIcons.record) }
                    .buttonStyle(.appIcon)
                    .accessibilityLabel("تسجيل")
                Button { } label: { Image(systemName: AppIcons.listen) }
                    .buttonStyle(.appIcon(tint: AppColors.teal))
                    .accessibilityLabel("استماع")
                Button { } label: { Image(systemName: AppIcons.retry) }
                    .buttonStyle(.appIcon(tint: AppColors.warning))
                    .accessibilityLabel("إعادة")
            }
        }
    }

    private var formSection: some View {
        section("النماذج") {
            AppTextField(
                placeholder: "البريد الإلكتروني",
                icon: "envelope",
                text: $email
            )
            AppTextField(
                placeholder: "كلمة المرور",
                icon: AppIcons.lock,
                text: $password,
                isSecure: true
            )
            AppTextField(
                placeholder: "البريد الإلكتروني",
                icon: "envelope",
                text: .constant("خطأ"),
                errorMessage: "البريد الإلكتروني غير صحيح"
            )

            HStack(spacing: AppSpacing.sm) {
                ForEach(Array(["كل القصص", "تعليمية", "قصص قصيرة"].enumerated()), id: \.offset) { index, title in
                    AppChip(title: title, isSelected: index == selectedChip) {
                        selectedChip = index
                    }
                }
            }

            HStack(spacing: AppSpacing.sm) {
                AppBadge(text: "مستوى: مبتدئ")
                AppBadge(text: "قريبًا", tint: AppColors.inkSoft, fill: AppColors.lockedFill)
                AppBadge(text: "جديد", tint: AppColors.coral, fill: AppColors.coralSoft)
            }
        }
    }

    private var moduleSection: some View {
        section("الأنشطة التعليمية") {
            StreakCard(
                streakDays: 7,
                progress: 0.6,
                remainingText: "درسان متبقيان لإكمال مستواك 🎯"
            )

            LazyVGrid(columns: columns, spacing: AppSpacing.md) {
                ForEach(LearningModule.available) { module in
                    ActivityCard(module: module) {}
                }
            }

            ActivityCard(module: .voiceBuddy, isLocked: true) {}

            TipCard(
                title: "نصيحة اليوم 💡",
                message: "القراءة اليومية لمدة 15 دقيقة تحسّن مفرداتك بشكل رائع!"
            )
        }
    }

    private var statSection: some View {
        section("الإحصائيات") {
            HStack(spacing: AppSpacing.md) {
                StatCard(value: "48", label: "جملة راجعها", caption: "هذا الشهر",
                         icon: AppIcons.writing, accent: AppColors.coral)
                StatCard(value: "12", label: "قصة مكتملة", caption: "هذا الشهر",
                         icon: AppIcons.reading, accent: AppColors.teal)
            }
            HStack(spacing: AppSpacing.md) {
                StatCard(value: "٪87", label: "نسبة الدقة", caption: "هذا الشهر",
                         icon: "target", accent: AppColors.success)
                StatCard(value: "23", label: "ألعاب لعبها", caption: "هذا الشهر",
                         icon: AppIcons.game, accent: AppColors.warning)
            }

            AppProgressBar(progress: 0.6)
            AppProgressBar(progress: 0.85, tint: AppColors.teal)
            AppProgressBar(progress: 0.3, tint: AppColors.warning)
        }
    }

    private var answerSection: some View {
        section("لعبة الكلمات") {
            Text("ما معنى كلمة \"شجاع\"؟")
                .font(AppTypography.headline)
                .foregroundStyle(AppColors.ink)

            AnswerOption(text: "خائف", state: .idle) {}
            AnswerOption(text: "قوي القلب", state: .correct) {}
            AnswerOption(text: "حزين", state: .incorrect) {}
            AnswerOption(text: "غاضب", state: .selected) {}
        }
    }

    // MARK: - Building blocks

    @ViewBuilder
    private func section<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            SectionHeader(title: title)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func swatchRow(_ name: String, _ colors: Color...) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            Text(name)
                .font(AppTypography.caption)
                .foregroundStyle(AppColors.inkSoft)
            HStack(spacing: AppSpacing.sm) {
                ForEach(Array(colors.enumerated()), id: \.offset) { _, color in
                    RoundedRectangle(cornerRadius: AppCornerRadius.md, style: .continuous)
                        .fill(color)
                        .frame(height: 48)
                        .overlay(
                            RoundedRectangle(cornerRadius: AppCornerRadius.md, style: .continuous)
                                .strokeBorder(AppColors.border, lineWidth: 1)
                        )
                }
            }
        }
    }
}

#Preview("Design System") {
    DesignSystemGallery()
}
