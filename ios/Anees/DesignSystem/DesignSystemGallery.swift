import SwiftUI

/// A living spec sheet for the Anees design system.
///
/// Not shipped in any user-facing flow — it exists so the whole visual language
/// can be reviewed on one canvas in an Xcode preview, and so a regression in a
/// shared token is obvious immediately.
struct DesignSystemGallery: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.xl) {
                section("الألوان") {
                    swatchRow("Coral", AppColors.coral, AppColors.coralDeep, AppColors.coralSoft)
                    swatchRow("Teal", AppColors.teal, AppColors.tealDeep, AppColors.tealSoft)
                    swatchRow("Semantic", AppColors.success, AppColors.warning, AppColors.error)
                }

                section("الخطوط") {
                    Text("أنيس").font(AppTypography.display)
                    Text("تعلم العربية .. ممتع وسهل").font(AppTypography.title)
                    Text("عنوان القسم").font(AppTypography.headline)
                    Text("نص أساسي يقرأه الطفل بسهولة ووضوح.")
                        .font(AppTypography.body)
                        .lineSpacing(AppTypography.lineSpacing)
                    Text("نص ثانوي أصغر").font(AppTypography.callout)
                        .foregroundStyle(AppColors.inkSoft)
                    Text("ب").font(AppTypography.letterShowcase)
                        .foregroundStyle(AppColors.coral)
                }

                section("الأزرار") {
                    Button("ابدأ التعلم") {}.buttonStyle(.appPrimary)
                    Button("استمع للمثال") {}.buttonStyle(.appSecondary)
                    Button("تخطّي") {}.buttonStyle(.appTertiary)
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

                section("البطاقات") {
                    ActivityCard(
                        title: "رفيق القراءة",
                        subtitle: "اقرأ وافهم",
                        icon: AppIcons.reading,
                        accent: AppColors.readingAccent
                    ) {}

                    ActivityCard(
                        title: "مصحح الكتابة",
                        subtitle: "حسّن إملاءك",
                        icon: AppIcons.writing,
                        accent: AppColors.writingAccent
                    ) {}

                    ActivityCard(
                        title: "صديقي الصوتي",
                        subtitle: "قريبًا",
                        icon: AppIcons.voiceBuddy,
                        accent: AppColors.inkSoft,
                        isLocked: true
                    ) {}
                }

                section("الإحصائيات") {
                    HStack(spacing: AppSpacing.md) {
                        StatCard(value: "7", label: "أيام متتالية",
                                 icon: AppIcons.streak, accent: AppColors.warning)
                        StatCard(value: "12", label: "قصة مكتملة",
                                 icon: AppIcons.library, accent: AppColors.teal)
                        StatCard(value: "٪87", label: "الكتابة",
                                 icon: AppIcons.writing, accent: AppColors.coral)
                    }
                }

                section("شريط التقدم") {
                    AppProgressBar(progress: 0.6)
                    AppProgressBar(progress: 0.85, tint: AppColors.teal)
                    AppProgressBar(progress: 0.3, tint: AppColors.warning)
                }
            }
            .padding(AppSpacing.screenMargin)
        }
        .background(AppColors.background)
        .environment(\.layoutDirection, .rightToLeft)
    }

    // MARK: - Building blocks

    @ViewBuilder
    private func section<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            Text(title)
                .font(AppTypography.headline)
                .foregroundStyle(AppColors.ink)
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
                        .frame(height: 56)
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
