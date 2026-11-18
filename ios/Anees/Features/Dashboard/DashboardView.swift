import SwiftUI

// MARK: - View model

/// Loads one child's dashboard.
///
/// Built with a child's id and never given another. Switching child goes back
/// through the child picker, which builds a new home screen and with it a new
/// one of these — so there is no moment at which this object holds one child's
/// figures under another child's name.
@MainActor
final class DashboardViewModel: ObservableObject {
    @Published private(set) var progress: ChildProgress?
    @Published private(set) var insights: ChildInsights?
    @Published private(set) var failure: ActivityFailure?
    @Published private(set) var insightsFailed = false
    /// تقرير الأسبوع, when the plan includes it (parent view only).
    @Published private(set) var weeklyReport: ActivityState<WeeklyReport> = .idle

    let childId: String
    private let api: AneesAPI

    init(api: AneesAPI, childId: String) {
        self.api = api
        self.childId = childId
    }

    var insightCard: InsightCard {
        InsightCard(insights, failed: insightsFailed)
    }

    func load() async {
        failure = nil
        do {
            progress = try await api.childProgress(childId: childId)
        } catch {
            failure = ActivityFailure(error)
            return
        }
        // The server says which sections the plan leaves out; those are not
        // requested at all (they would only answer feature_locked).
        async let summary: Void = loadInsightsIfIncluded()
        async let report: Void = loadWeeklyReportIfIncluded()
        _ = await (summary, report)
    }

    /// The child's AI card on the free plan: the owl line, no request.
    var summaryIsLocked: Bool { progress?.isLocked("dashboard_ai_summary") ?? false }

    private func loadInsightsIfIncluded() async {
        guard !summaryIsLocked else { insights = nil; return }
        await loadInsights()
    }

    private func loadWeeklyReportIfIncluded() async {
        guard let progress, !progress.isLocked("weekly_report") else {
            weeklyReport = .idle
            return
        }
        weeklyReport = .loading
        do {
            weeklyReport = .loaded(try await api.weeklyReport(childId: childId))
        } catch {
            weeklyReport = .failed(ActivityFailure(error))
        }
    }

    /// Separate from the figures, and allowed to fail without them: the
    /// summary is the one part of the screen that depends on a model being
    /// available, and the numbers must not wait for it or go down with it.
    private func loadInsights() async {
        insightsFailed = false
        do {
            insights = try await api.childInsights(childId: childId)
        } catch {
            insightsFailed = true
        }
    }
}

// MARK: - Screen

/// لوحة التقدم — the child's own progress, and the way in to the parent's view.
///
/// What the child sees is deliberately the gentle half: stars instead of
/// percentages, days instead of minutes, and a summary written to them. The
/// exact figures, the recurring spelling mistakes, and the summary written
/// *about* them are behind the parent gate in `ParentProgressView`.
struct DashboardView: View {
    let child: Child
    let onSwitchChild: () -> Void

    @StateObject private var model: DashboardViewModel
    @State private var gate: ParentGate?
    @State private var isShowingParentView = false

    private let api: AneesAPI

    init(api: AneesAPI, child: Child, onSwitchChild: @escaping () -> Void) {
        self.api = api
        self.child = child
        self.onSwitchChild = onSwitchChild
        _model = StateObject(wrappedValue: DashboardViewModel(api: api, childId: child.id))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                ChildIdentityCard(child: child)

                if let progress = model.progress {
                    content(progress)
                } else if let failure = model.failure {
                    ActivityError(failure: failure) {
                        Task { await model.load() }
                    }
                } else {
                    ActivityLoading(message: "نجهّز لوحة تقدّمك…")
                }
            }
            .padding(AppSpacing.screenMargin)
        }
        .refreshable { await model.load() }
        .safeAreaInset(edge: .top, spacing: 0) {
            HomeHeader(child: child, title: "لوحة التقدم", onSwitchChild: onSwitchChild)
        }
        .task { await model.load() }
        .sheet(item: $gate) { question in
            ParentGateView(gate: question) {
                gate = nil
                isShowingParentView = true
            }
        }
        .sheet(isPresented: $isShowingParentView) {
            if let progress = model.progress {
                ParentProgressView(
                    child: child, progress: progress, insights: model.insights,
                    weeklyReport: model.weeklyReport
                )
            }
        }
    }

    @ViewBuilder
    private func content(_ progress: ChildProgress) -> some View {
        HStack(spacing: AppSpacing.md) {
            StatCard(
                value: progress.points.arabicCount, label: "نقاطي",
                icon: AppIcons.star, accent: AppColors.amber
            )
            StatCard(
                value: progress.streakDays.arabicCount,
                label: progress.streakDays.streakNoun,
                icon: AppIcons.streak, accent: AppColors.coral
            )
        }

        VStack(alignment: .leading, spacing: AppSpacing.md) {
            SectionHeader(title: "أنشطتي")
            VStack(spacing: AppSpacing.sm) {
                ForEach(progress.activities) { activity in
                    ChildActivityRow(activity: activity)
                }
            }
        }

        let week = WeekSummary(progress.weeklyActivity)
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            SectionHeader(title: "أسبوعي")
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                WeekChart(week: week)
                Text(week.childLine)
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.inkSoft)
                    .arabicText()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .appCard(padding: AppSpacing.md)
        }

        VStack(alignment: .leading, spacing: AppSpacing.md) {
            SectionHeader(title: "ماذا يقول أنيس؟")
            if model.summaryIsLocked {
                // The free plan: a friendly line from the owl in the summary's
                // place — no price, no button. The child's own view never
                // sells anything.
                OwlLineCard(text: "أنيس يتابع كل ما تتعلمه ويفرح بكل خطوة. واصل، أنت تتقدّم!")
            } else {
                InsightCardView(card: model.insightCard)
            }
        }

        Button {
            gate = .random()
        } label: {
            Label("عرض وليّ الأمر", systemImage: AppIcons.lock)
        }
        .buttonStyle(.appSecondary)
        .accessibilityHint(Text("يفتح التفاصيل الكاملة بعد سؤال قصير"))
    }
}

// MARK: - Identity

/// Who this dashboard belongs to: avatar, name, and the child's number.
struct ChildIdentityCard: View {
    let child: Child

    var body: some View {
        HStack(spacing: AppSpacing.md) {
            AvatarView(avatar: child.avatar, size: 64)

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                HStack(spacing: AppSpacing.sm) {
                    // Isolated: a name is text of unknown direction.
                    Text(child.name.bidiIsolated)
                        .font(AppTypography.headline)
                        .foregroundStyle(AppColors.ink)
                        .lineLimit(1)

                    if let number = child.numberLabel {
                        AppBadge(text: number)
                    }
                }

                Text(child.summary)
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.inkSoft)
            }

            Spacer(minLength: 0)
        }
        .appCard(padding: AppSpacing.md)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Activity row (child)

/// One activity, as the child sees it: its picture, its name, and stars.
private struct ChildActivityRow: View {
    let activity: ActivityProgress

    var body: some View {
        HStack(spacing: AppSpacing.md) {
            ModuleIllustration(module: activity.module)
                .frame(width: 40, height: 40)
                .padding(AppSpacing.sm)
                .background(Circle().fill(activity.module.fill))

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text(activity.module.title)
                    .font(AppTypography.bodyEmphasis)
                    .foregroundStyle(AppColors.ink)
                Text(activity.standing.label)
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.inkSoft)
            }

            Spacer(minLength: AppSpacing.sm)

            StarRow(filled: activity.standing.stars)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(padding: AppSpacing.md)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(activity.module.title))
        .accessibilityValue(Text(activity.standing.label))
    }
}

/// Three stars, some of them earned.
struct StarRow: View {
    let filled: Int

    var body: some View {
        HStack(spacing: AppSpacing.xs) {
            ForEach(0..<3, id: \.self) { index in
                Image(systemName: AppIcons.star)
                    .font(AppTypography.icon(.medium))
                    .foregroundStyle(index < filled ? AppColors.amber : AppColors.border)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - The owl's line (free plan)

/// What the child sees where the AI summary would be on the free plan.
struct OwlLineCard: View {
    let text: String

    var body: some View {
        HStack(alignment: .center, spacing: AppSpacing.md) {
            AneesOwl()
                .frame(width: 52, height: 58)
                .accessibilityHidden(true)
            Text(text)
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.ink)
                .arabicText()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(AppSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.lg, style: .continuous)
                .fill(AppColors.mint)
        )
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Summary card

/// The owl's summary, written to the child.
struct InsightCardView: View {
    let card: InsightCard

    var body: some View {
        HStack(alignment: .top, spacing: AppSpacing.md) {
            AneesOwl(mood: card == .loading ? .excited : .calm)
                .frame(width: 52, height: 58)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                switch card {
                case .ready(let strengths, let practice):
                    ForEach(strengths, id: \.self) { sentence in
                        row(sentence, icon: AppIcons.star, tint: AppColors.amber)
                    }
                    ForEach(practice, id: \.self) { sentence in
                        row(sentence, icon: AppIcons.nextArrow, tint: AppColors.teal)
                    }
                default:
                    Text(card.message ?? "")
                        .font(AppTypography.callout)
                        .foregroundStyle(AppColors.inkSoft)
                        .arabicText()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(AppSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.lg, style: .continuous)
                .fill(AppColors.mint)
        )
        .accessibilityElement(children: .combine)
    }

    private func row(_ text: String, icon: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AppSpacing.sm) {
            Image(systemName: icon)
                .font(AppTypography.icon(.medium))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.ink)
                .arabicText()
        }
    }
}

extension ParentGate: Identifiable {
    var id: String { "\(first)×\(second)" }
}

#Preview {
    DashboardView(
        api: AneesAPI(tokenProvider: { nil }),
        child: Child(
            id: "c", number: 1001, parentId: "p", name: "ليان", age: 7,
            avatar: .rabbit, level: .beginner, points: 447, streakDays: 5
        ),
        onSwitchChild: {}
    )
    .background(AppColors.background)
    .aneesRightToLeft()
}
