import SwiftUI

/// لوحة الأهل — what the parent needs to know, and what to do about it.
@MainActor
final class ParentDashboardViewModel: ObservableObject {
    @Published private(set) var progress: ChildProgress?
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private let api: AneesAPI
    private let childId: String

    init(api: AneesAPI, childId: String) {
        self.api = api
        self.childId = childId
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            progress = try await api.childProgress(childId: childId)
        } catch let error as APIError {
            errorMessage = error.errorDescription
        } catch {
            errorMessage = APIError.offline.errorDescription
        }
    }
}

struct ParentDashboardView: View {
    @StateObject private var model: ParentDashboardViewModel

    init(api: AneesAPI, childId: String) {
        _model = StateObject(
            wrappedValue: ParentDashboardViewModel(api: api, childId: childId)
        )
    }

    var body: some View {
        Group {
            if let progress = model.progress {
                content(progress)
            } else if let message = model.errorMessage {
                failure(message)
            } else {
                // Everything else is "not here yet", including the frame before
                // `.task` has run. This used to be three conditions with no
                // else, so that first frame — not loading, no data, no error —
                // matched none of them and the parent got a blank screen.
                loading
            }
        }
        .task { await model.load() }
    }

    private func content(_ progress: ChildProgress) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
            header(progress)
            statGrid(progress)
            WeeklyChart(days: progress.weeklyActivity)

            if !progress.commonErrors.isEmpty {
                errorPanel(progress.commonErrors)
            }
        }
    }

    private func header(_ progress: ChildProgress) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text(progress.name)
                .font(AppTypography.title)
                .foregroundStyle(AppColors.ink)

            HStack(spacing: AppSpacing.sm) {
                Text(progress.age.arabicYears)
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.inkSoft)
                AppBadge(text: LearningLevel(rawValue: progress.level)?.title ?? progress.level)
                if progress.streakDays > 0 {
                    AppBadge(
                        text: "\(progress.streakDays.arabicDays) 🔥",
                        tint: AppColors.warning, fill: AppColors.warningSoft
                    )
                }
            }
        }
        .padding(.top, AppSpacing.sm)
    }

    private func statGrid(_ progress: ChildProgress) -> some View {
        VStack(spacing: AppSpacing.md) {
            HStack(spacing: AppSpacing.md) {
                StatCard(
                    value: progress.writing.attempts.arabicCount,
                    label: "جملة راجعها", caption: writingCaption(progress),
                    icon: AppIcons.writing, accent: AppColors.writingAccent
                )
                StatCard(
                    value: progress.storiesCreated.arabicCount,
                    label: "قصة مكتملة",
                    icon: AppIcons.reading, accent: AppColors.readingAccent
                )
            }
            HStack(spacing: AppSpacing.md) {
                StatCard(
                    value: progress.pronunciation.averageScore.arabicCount + "%",
                    label: "دقة النطق",
                    icon: AppIcons.pronunciation, accent: AppColors.pronunciationAccent
                )
                StatCard(
                    value: progress.handwriting.averageScore.arabicCount + "%",
                    label: "جودة الخط",
                    icon: AppIcons.handwriting, accent: AppColors.handwritingAccent
                )
            }
            HStack(spacing: AppSpacing.md) {
                StatCard(
                    value: progress.gamesPlayed.arabicCount,
                    label: "ألعاب لعبها",
                    caption: progress.gamesPlayed > 0
                        ? "أفضل نتيجة \(progress.bestGameAccuracy.arabicCount)%" : nil,
                    icon: AppIcons.game, accent: AppColors.gameAccent
                )
                StatCard(
                    value: progress.achievementsEarned.arabicCount,
                    label: "إنجاز",
                    icon: AppIcons.achievements, accent: AppColors.amber
                )
            }
        }
    }

    /// An average over zero attempts is not zero — it is unknown.
    ///
    /// Showing "0%" for a child who has not tried writing yet reads as a
    /// failing grade rather than an empty slate, which is exactly the wrong
    /// thing to show a parent on day one.
    private func writingCaption(_ progress: ChildProgress) -> String? {
        progress.writing.attempts > 0
            ? "دقة \(progress.writing.averageScore.arabicCount)%"
            : "لم يبدأ بعد"
    }

    private func errorPanel(_ errors: [CommonError]) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            SectionHeader(title: "أكثر الأخطاء تكرارًا")

            ForEach(errors) { item in
                CommonErrorRow(error: item)
            }
        }
    }

    private var loading: some View {
        VStack(spacing: AppSpacing.md) {
            Spacer(minLength: AppSpacing.xxl)
            ProgressView().tint(AppColors.coral)
            Text("نجمع تقرير المتابعة…")
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.inkSoft)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: AppSpacing.md) {
            Spacer(minLength: AppSpacing.xxl)
            FormBanner(message: message, kind: .error)
            Button("حاول مرة أخرى") { Task { await model.load() } }
                .buttonStyle(.appTertiary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Weekly chart

/// نشاط الأسبوع.
///
/// Drawn by hand rather than with Swift Charts: the whole figure is seven bars
/// and a baseline, and Charts would need its own RTL handling for the axis
/// order. Laying it out in an `HStack` gets the Saturday-first ordering from the
/// same layout direction as everything else.
private struct WeeklyChart: View {
    let days: [DailyActivity]

    private var peak: Int {
        max(days.map(\.activities).max() ?? 0, 1)
    }

    private var total: Int {
        days.reduce(0) { $0 + $1.activities }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            HStack {
                SectionHeader(title: "نشاط الأسبوع")
                Spacer()
                Text("\(total.arabicCount) نشاط")
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.inkSoft)
            }

            if total == 0 {
                // An empty chart of seven zero-height bars looks broken. Say so.
                Text("لا يوجد نشاط هذا الأسبوع")
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.inkSoft)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, AppSpacing.lg)
            } else {
                HStack(alignment: .bottom, spacing: AppSpacing.sm) {
                    ForEach(days) { day in
                        VStack(spacing: AppSpacing.xs) {
                            // Quiet days keep a visible stub so the column is
                            // still tappable and the week reads as seven days
                            // rather than four.
                            Capsule()
                                .fill(day.activities > 0 ? AppColors.coral : AppColors.border)
                                .frame(
                                    height: day.activities > 0
                                        ? max(6, 90 * CGFloat(day.activities) / CGFloat(peak))
                                        : 4
                                )

                            Text(day.label)
                                .font(AppTypography.caption)
                                .foregroundStyle(AppColors.inkSoft)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(Text(
                            "\(day.label): \(day.activities.arabicCount) نشاط"
                        ))
                    }
                }
                .frame(height: 120, alignment: .bottom)
            }
        }
        .appCard(padding: AppSpacing.md)
    }
}

// MARK: - Error panel

private struct CommonErrorRow: View {
    let error: CommonError

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack {
                Text(error.title)
                    .font(AppTypography.bodyEmphasis)
                    .foregroundStyle(AppColors.ink)
                Spacer(minLength: 0)
                Text("\(error.occurrences.arabicCount) مرة")
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.coral)
            }

            if !error.examples.isEmpty {
                HStack(spacing: AppSpacing.sm) {
                    ForEach(error.examples) { example in
                        // The wrong form is shown struck through beside the
                        // right one. A parent recognises the pattern from the
                        // pair far faster than from a category name alone.
                        HStack(spacing: AppSpacing.xs) {
                            Text(example.wrong)
                                .strikethrough()
                                .foregroundStyle(AppColors.inkFaint)
                            Text(example.correct)
                                .foregroundStyle(AppColors.success)
                        }
                        .font(AppTypography.caption)
                        .padding(.horizontal, AppSpacing.sm)
                        .padding(.vertical, AppSpacing.xs)
                        .background(Capsule().fill(AppColors.backgroundAlt))
                    }
                }
            }

            Text(error.hint)
                .font(AppTypography.caption)
                .foregroundStyle(AppColors.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(padding: AppSpacing.md)
        .accessibilityElement(children: .combine)
    }
}
