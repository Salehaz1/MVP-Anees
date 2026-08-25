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
        .sheet(item: $openModule, onDismiss: {
            // Activities change streaks, points, and level progress. Refresh on
            // the way out so the home screen is not stale the moment a child
            // finishes something.
            Task { await session.refreshActiveChild() }
        }) { module in
            ActivityDestination(module: module, api: session.api, childId: child.id)
                .environmentObject(session)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .home:         homeTab
        case .library:      LibraryView(api: session.api, childId: child.id)
        case .achievements: AchievementsView(api: session.api, childId: child.id)
        case .parent:       ParentDashboardView(api: session.api, childId: child.id)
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
            }

            TipCard(title: "نصيحة اليوم 💡", message: Self.tipOfTheDay())
        }
    }

    private var greeting: some View {
        HStack(alignment: .top, spacing: AppSpacing.md) {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                // Isolated: a name is arbitrary text of unknown direction, and
                // dropping one unmarked into an RTL sentence lets bidi reorder
                // it against the "!" — a Latin name rendered mangled next to
                // the greeting.
                Text("أهلاً \(child.name.bidiIsolated)! 👋")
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

#Preview {
    HomeView(child: Child(
        id: "c", parentId: "p", name: "سارة", age: 8,
        avatar: .cat, level: .intermediate,
        points: 1240, streakDays: 7, levelProgress: 0.6
    ))
    .environmentObject(AppSession(auth: MockAuthService()))
    .aneesRightToLeft()
}
