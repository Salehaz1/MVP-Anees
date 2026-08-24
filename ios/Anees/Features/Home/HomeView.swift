import SwiftUI

/// The child's home screen.
///
/// Everything shown here comes from the active child in `AppSession` — no
/// hardcoded names or numbers. The streak and level progress refresh when the
/// screen appears and on pull-to-refresh, so finishing an activity and coming
/// back shows the updated figures.
struct HomeView: View {
    @EnvironmentObject private var session: AppSession
    let child: Child

    @State private var tab: AppTab = .home
    @State private var openModule: LearningModule?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                content.padding(AppSpacing.screenMargin)
            }
            .refreshable {
                await session.refreshActiveChild()
            }

            AppTabBar(selection: $tab)
        }
        .background(AppColors.background)
        .task {
            await session.refreshActiveChild()
        }
        .sheet(item: $openModule) { module in
            ModulePlaceholderView(module: module)
        }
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
                remainingText: remainingText
            )

            VStack(alignment: .leading, spacing: AppSpacing.md) {
                SectionHeader(title: "الأنشطة التعليمية")

                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: AppSpacing.md),
                        GridItem(.flexible(), spacing: AppSpacing.md),
                    ],
                    spacing: AppSpacing.md
                ) {
                    ForEach(LearningModule.available) { module in
                        ActivityCard(module: module) { openModule = module }
                    }
                }

                ActivityCard(module: .voiceBuddy, isLocked: true) {}
            }

            TipCard(title: "نصيحة اليوم 💡", message: Self.tipOfTheDay())
        }
    }

    private var greeting: some View {
        HStack(alignment: .top, spacing: AppSpacing.md) {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text("أهلاً \(child.name)! 👋")
                    .font(AppTypography.title)
                    .foregroundStyle(AppColors.ink)
                Text(Self.greetingSubtitle())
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

    /// "درسان متبقيان لإكمال مستواك" — but only when that is true.
    ///
    /// The mockup shows a fixed two-lessons-remaining line. Showing it at 100%
    /// would be wrong, and showing "درسان" for any number is wrong in Arabic,
    /// which has a distinct dual form: درس / درسان / دروس.
    private var remainingText: String {
        let remaining = Int(((1 - child.levelProgress) * 10).rounded())
        switch remaining {
        case 0:  return "أكملت مستواك! 🎉"
        case 1:  return "درس واحد متبقٍ لإكمال مستواك 🎯"
        case 2:  return "درسان متبقيان لإكمال مستواك 🎯"
        default: return "\(remaining.arabicCount) دروس متبقية لإكمال مستواك 🎯"
        }
    }

    private static func greetingSubtitle() -> String {
        let hour = AppLocale.calendar.component(.hour, from: .now)
        switch hour {
        case 5..<12:  return "صباح الخير! جاهز لتتعلم شيئًا جديدًا؟"
        case 12..<17: return "جاهز لتتعلم شيئًا جديدًا اليوم؟"
        case 17..<21: return "مساء الخير! وقت قصة قبل النوم؟"
        default:      return "وقت متأخر — درس قصير ثم ننام 🌙"
        }
    }

    /// Rotates daily rather than randomly, so a child who reopens the app twice
    /// in an hour sees the same tip and it reads as "today's tip" rather than
    /// noise.
    private static func tipOfTheDay() -> String {
        let tips = [
            "القراءة اليومية لمدة 15 دقيقة تحسّن مفرداتك بشكل رائع!",
            "انطق الحرف بصوت واضح، وستلاحظ تحسّنًا سريعًا في نطقك.",
            "اكتب الحرف ببطء أول مرة، ثم أسرع بعد أن يصبح شكله جميلًا.",
            "الكلمة الجديدة تحتاج أن تستخدمها ثلاث مرات لتتذكرها.",
            "لا بأس بالخطأ — كل خطأ يعلّمك شيئًا لن تنساه.",
            "اقرأ القصة بصوت مسموع، فهذا يساعدك على الفهم أكثر.",
            "راجع ما تعلمته أمس قبل أن تبدأ درس اليوم.",
        ]
        let day = AppLocale.calendar.ordinality(of: .day, in: .era, for: .now) ?? 0
        return tips[day % tips.count]
    }
}

/// Placeholder shown when an activity card is tapped.
///
/// Each module's backend is implemented and its API client method exists; the
/// screens land in their own phases. Naming the module and its state is more
/// useful during a phase-by-phase build than a blank sheet.
private struct ModulePlaceholderView: View {
    @Environment(\.dismiss) private var dismiss
    let module: LearningModule

    var body: some View {
        VStack(spacing: AppSpacing.lg) {
            SheetHeader(title: module.title, subtitle: module.subtitle) { dismiss() }

            Spacer()

            Image(systemName: module.icon)
                .font(.system(size: 56))
                .foregroundStyle(module.accent)

            VStack(spacing: AppSpacing.sm) {
                Text("الخادم جاهز لهذا النشاط")
                    .font(AppTypography.headline)
                    .foregroundStyle(AppColors.ink)
                Text("شاشة النشاط قيد التطوير")
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.inkSoft)
            }

            Spacer()

            Button("رجوع") { dismiss() }
                .buttonStyle(.appTertiary)
        }
        .padding(AppSpacing.screenMargin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.background)
    }
}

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

#Preview {
    HomeView(child: Child(
        id: "c", parentId: "p", name: "سارة", age: 8,
        avatar: .cat, level: .intermediate,
        points: 1240, streakDays: 7, levelProgress: 0.6
    ))
    .environmentObject(AppSession(auth: MockAuthService()))
    .aneesRightToLeft()
}
