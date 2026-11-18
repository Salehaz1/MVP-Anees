import SwiftUI

/// The child's home screen.
///
/// Everything shown here comes from the active child in `AppSession` — no
/// hardcoded names or numbers. The streak and level progress refresh when the
/// screen appears and on pull-to-refresh, so finishing an activity and coming
/// back shows the updated figures.
///
/// The home tab is the orbit: the owl in the middle of the six activities. The
/// screen's job is to give it room, tell it when an activity has closed, and
/// present whatever it asks to open — through the same sheet and the same
/// `ActivityDestination` the old grid of tiles used. The orbit itself is in
/// `Features/Home/Orbit`.
struct HomeView: View {
    @EnvironmentObject private var session: AppSession
    @EnvironmentObject private var entitlements: EntitlementStore
    @EnvironmentObject private var store: StoreService
    let child: Child

    @State private var tab: AppTab = .home
    @State private var openModule: LearningModule?
    /// True while the owl is in the child's hand. See `homeTab`.
    @State private var isHoldingOwl = false

    var body: some View {
        VStack(spacing: 0) {
            tabContent

            AppTabBar(selection: $tab)
        }
        .background(AppColors.background)
        // Locked activities wear a lock on the orbit; tapping one opens the
        // child-facing locked screen (ActivityDestination).
        .environment(\.lockedModules, entitlements.lockedModules(for: child.id))
        .task {
            await session.refreshActiveChild()
            await entitlements.refresh()
        }
        .sheet(item: $openModule, onDismiss: {
            // Activities change streaks, points, and level progress. Refresh on
            // the way out so the home screen is not stale the moment a child
            // finishes something.
            Task { await session.refreshActiveChild() }
        }) { module in
            ActivityDestination(module: module, api: session.api, childId: child.id)
                .timed(as: module, api: session.api, childId: child.id)
                .environmentObject(session)
                .environmentObject(entitlements)
                .environmentObject(store)
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case .home:
            homeTab
        case .dashboard:
            DashboardView(api: session.api, child: child) {
                session.deselectChild()
            }
        case .library, .achievements, .parent:
            ScrollView {
                otherTab.padding(AppSpacing.screenMargin)
            }
            .refreshable {
                await session.refreshActiveChild()
            }
        }
    }

    @ViewBuilder
    private var otherTab: some View {
        switch tab {
        case .home, .dashboard: EmptyView()
        case .library:      LibraryView(api: session.api, childId: child.id)
        case .achievements: AchievementsView(api: session.api, childId: child.id)
        case .parent:       ParentDashboardView(api: session.api, childId: child.id)
        }
    }

    // MARK: - Home tab

    private var homeTab: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: AppSpacing.md) {
                    greeting
                        .padding(.horizontal, AppSpacing.screenMargin)

                    OrbitView(
                        modules: LearningModule.available,
                        side: Self.orbitSide(in: proxy.size),
                        isActivityOpen: openModule != nil,
                        isHoldingOwl: $isHoldingOwl
                    ) { module in
                        openModule = module
                    }

                    VStack(spacing: AppSpacing.md) {
                        LearningProgressCard(
                            progress: child.levelProgress,
                            streakDays: child.streakDays,
                            remainingText: remainingText
                        )

                        // 🎮 مجموعة الألعاب. Self-contained: the card, its
                        // presentation state, and the whole section live in
                        // Features/Games, so this screen gains nothing but the
                        // line.
                        GamesEntry(childId: child.id)

                        TipCard(title: "نصيحة اليوم 💡", message: Self.tipOfTheDay())
                    }
                    .padding(.horizontal, AppSpacing.screenMargin)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, AppSpacing.xs)
                .padding(.bottom, AppSpacing.lg)
            }
            // A drag that begins on the owl belongs to the owl. Without this
            // the page scrolls under it whenever the child's finger drifts up
            // or down, and the owl is torn out of their hand.
            .scrollDisabled(isHoldingOwl)
            .refreshable {
                await session.refreshActiveChild()
            }
            // An inset rather than a sibling above the scroll view, so content
            // scrolls up under the wave instead of being cut off in a straight
            // line beneath it.
            .safeAreaInset(edge: .top, spacing: 0) {
                HomeHeader(child: child) {
                    session.deselectChild()
                }
            }
        }
    }

    /// The largest ring that still leaves the progress card on screen.
    ///
    /// Width is the natural limit — the ring wants to be as wide as the phone.
    /// But on a short phone a full-width ring pushes the progress card below
    /// the fold, and the first screen a child sees should show both. So the
    /// ring also gets a height budget: what is left of the viewport after the
    /// header, the greeting, the hint line, and the card.
    ///
    /// Clamped at both ends. Below 280 the bubbles are too small for a child's
    /// finger, and scrolling a little is the better failure. Above 420 it
    /// stops looking like a ring and starts looking like a layout.
    static func orbitSide(in viewport: CGSize) -> CGFloat {
        let greetingHeight: CGFloat = 76
        let hintHeight: CGFloat = 28
        let progressHeight: CGFloat = 92
        let gaps = AppSpacing.md * 3 + AppSpacing.sm

        let byWidth = viewport.width - AppSpacing.sm * 2
        let byHeight = viewport.height
            - HomeHeader.approximateHeight
            - greetingHeight - hintHeight - progressHeight - gaps

        return min(max(min(byWidth, byHeight), 280), 420)
    }

    private var greeting: some View {
        VStack(spacing: AppSpacing.xs) {
            HStack(spacing: AppSpacing.sm) {
                Text("مرحبًا يا بطل!")
                    .font(AppTypography.title)
                    .foregroundStyle(AppColors.tealDeep)

                Image(systemName: AppIcons.star)
                    .font(AppTypography.icon(.feature))
                    .foregroundStyle(AppColors.amber)
                    .accessibilityHidden(true)
            }

            Text("ماذا تتعلم اليوم مع أنيس؟")
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.inkSoft)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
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
    let session = AppSession(auth: MockAuthService())
    return HomeView(child: Child(
        id: "c", parentId: "p", name: "ليان", age: 8,
        avatar: .cat, level: .intermediate,
        points: 320, streakDays: 7, levelProgress: 0.65
    ))
    .environmentObject(session)
    .environmentObject(session.entitlements)
    .environmentObject(StoreService())
    .aneesRightToLeft()
}
