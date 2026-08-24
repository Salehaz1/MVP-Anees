import SwiftUI

/// The child's home screen.
///
/// Phase 4 delivers the layout and navigation shell against session data. The
/// activity tiles do not open anything yet — each module lands in its own phase
/// (8 through 13), and the tab destinations in phases 15 through 17.
struct HomeView: View {
    @EnvironmentObject private var session: AppSession
    let child: Child

    @State private var tab: AppTab = .home

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                content.padding(AppSpacing.screenMargin)
            }
            AppTabBar(selection: $tab)
        }
        .background(AppColors.background)
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .home:         homeTab
        case .library:      ComingSoonTab(title: "مكتبتي", phase: "المرحلة ١٥")
        case .achievements: ComingSoonTab(title: "إنجازاتي", phase: "المرحلة ١٦")
        case .parent:       ComingSoonTab(title: "لوحة الأهل", phase: "المرحلة ١٧")
        }
    }

    private var homeTab: some View {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
            greeting

            StreakCard(
                streakDays: child.streakDays,
                progress: child.levelProgress,
                remainingText: "درسان متبقيان لإكمال مستواك 🎯"
            )

            VStack(alignment: .leading, spacing: AppSpacing.md) {
                SectionHeader(title: "الأنشطة التعليمية")

                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: AppSpacing.md),
                        GridItem(.flexible(), spacing: AppSpacing.md)
                    ],
                    spacing: AppSpacing.md
                ) {
                    ForEach(LearningModule.available) { module in
                        ActivityCard(module: module) {
                            // Destinations land in phases 8–13.
                        }
                    }
                }

                ActivityCard(module: .voiceBuddy, isLocked: true) {}
            }

            TipCard(
                title: "نصيحة اليوم 💡",
                message: "القراءة اليومية لمدة 15 دقيقة تحسّن مفرداتك بشكل رائع!"
            )
        }
    }

    private var greeting: some View {
        HStack(alignment: .top, spacing: AppSpacing.md) {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text("أهلاً \(child.name)! 👋")
                    .font(AppTypography.title)
                    .foregroundStyle(AppColors.ink)
                Text("جاهزة لتتعلم شيء جديد اليوم؟")
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.inkSoft)
            }

            Spacer(minLength: 0)

            Button {
                session.deselectChild()
            } label: {
                AvatarView(avatar: child.avatar, size: 48)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("تبديل الطفل"))
        }
        .padding(.top, AppSpacing.sm)
    }
}

/// Placeholder for tab destinations that arrive in later phases.
///
/// Naming the phase is deliberate: an empty tab with no explanation reads as a
/// bug during review, and this app is being built and demoed one phase at a time.
private struct ComingSoonTab: View {
    let title: String
    let phase: String

    var body: some View {
        VStack(spacing: AppSpacing.md) {
            Spacer(minLength: AppSpacing.xxl)

            Image(systemName: "hourglass")
                .font(.system(size: 40))
                .foregroundStyle(AppColors.inkFaint)

            Text(title)
                .font(AppTypography.title)
                .foregroundStyle(AppColors.ink)

            AppBadge(text: phase, tint: AppColors.inkSoft, fill: AppColors.lockedFill)

            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}
