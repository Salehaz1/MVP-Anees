import SwiftUI

/// إنجازاتي — what the child has earned, and what is still within reach.
@MainActor
final class AchievementsViewModel: ObservableObject {
    @Published private(set) var achievements: [Achievement] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private let api: AneesAPI
    private let childId: String

    init(api: AneesAPI, childId: String) {
        self.api = api
        self.childId = childId
    }

    var earned: [Achievement] { achievements.filter(\.earned) }
    var locked: [Achievement] { achievements.filter { !$0.earned } }

    var earnedPoints: Int {
        earned.reduce(0) { $0 + $1.points }
    }

    /// The locked badge the child is closest to.
    ///
    /// Surfaced above the rest because "one more story" is actionable in a way
    /// that a grid of grey badges is not.
    var nextUp: Achievement? {
        locked.filter { $0.progress > 0 }.max(by: { $0.progress < $1.progress })
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            achievements = try await api.achievements(childId: childId)
        } catch let error as APIError {
            errorMessage = error.errorDescription
        } catch {
            errorMessage = APIError.offline.errorDescription
        }
    }
}

struct AchievementsView: View {
    @StateObject private var model: AchievementsViewModel

    init(api: AneesAPI, childId: String) {
        _model = StateObject(
            wrappedValue: AchievementsViewModel(api: api, childId: childId)
        )
    }

    // Adaptive: the badge circle is 64pt and the title beneath it wraps to two
    // lines, so a fixed three columns crowds on a small phone.
    private let columns = [GridItem(.adaptive(minimum: 96), spacing: AppSpacing.md)]

    var body: some View {
        Group {
            if model.isLoading && model.achievements.isEmpty {
                loading
            } else if let message = model.errorMessage, model.achievements.isEmpty {
                failure(message)
            } else {
                content
            }
        }
        .task { await model.load() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
            summary

            if let next = model.nextUp {
                NextUpCard(achievement: next)
            }

            if !model.earned.isEmpty {
                section("إنجازاتك", model.earned)
            }

            if !model.locked.isEmpty {
                section("لم تصل إليها بعد", model.locked)
            }
        }
    }

    private var summary: some View {
        HStack(spacing: AppSpacing.md) {
            StatCard(
                value: model.earned.count.arabicCount,
                label: "إنجاز",
                icon: AppIcons.achievements,
                accent: AppColors.amber
            )
            StatCard(
                value: model.earnedPoints.arabicCount,
                label: "نقطة",
                icon: AppIcons.star,
                accent: AppColors.coral
            )
        }
    }

    private func section(_ title: String, _ items: [Achievement]) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            SectionHeader(title: title)
            LazyVGrid(columns: columns, spacing: AppSpacing.md) {
                ForEach(items) { AchievementBadge(achievement: $0) }
            }
        }
    }

    private var loading: some View {
        VStack(spacing: AppSpacing.md) {
            Spacer(minLength: AppSpacing.xxl)
            ProgressView().tint(AppColors.coral)
            Text("نحسب إنجازاتك…")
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

// MARK: - Badge

private struct AchievementBadge: View {
    let achievement: Achievement

    var body: some View {
        VStack(spacing: AppSpacing.sm) {
            ZStack {
                Circle()
                    .fill(achievement.earned ? AppColors.amberSoft : AppColors.lockedFill)
                    .frame(width: 64, height: 64)

                Text(achievement.icon)
                    .font(AppTypography.emoji(.badge))
                    // Locked badges are dimmed rather than hidden or replaced
                    // with a padlock: the child should see *which* reward is
                    // waiting, not that something unnamed exists.
                    .opacity(achievement.earned ? 1 : 0.35)
            }

            Text(achievement.title)
                .font(AppTypography.caption)
                .foregroundStyle(achievement.earned ? AppColors.ink : AppColors.inkSoft)
                .multilineTextAlignment(.center)
                .lineLimit(2)

            if !achievement.earned && achievement.progress > 0 {
                AppProgressBar(
                    progress: achievement.progress,
                    tint: AppColors.amber,
                    height: 4
                )
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, AppSpacing.sm)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(accessibilityLabel))
    }

    private var accessibilityLabel: String {
        if achievement.earned {
            return "\(achievement.title). حصلت عليه. \(achievement.description)"
        }
        let percent = Int(achievement.progress * 100)
        return "\(achievement.title). لم تحصل عليه بعد، \(percent.arabicCount) بالمئة. "
            + achievement.description
    }
}

/// The nearest locked achievement.
///
/// A grid of grey badges says "you have not done enough". One card saying which
/// badge is closest, with its description, says what to do next.
private struct NextUpCard: View {
    let achievement: Achievement

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.md) {
                Text(achievement.icon)
                    .font(AppTypography.emoji(.badge))
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(AppColors.surface))

                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    Text("أقرب إنجاز")
                        .font(AppTypography.caption)
                        .foregroundStyle(AppColors.inkSoft)
                    Text(achievement.title)
                        .font(AppTypography.bodyEmphasis)
                        .foregroundStyle(AppColors.ink)
                }

                Spacer(minLength: 0)

                Text("\(Int(achievement.progress * 100).arabicCount)%")
                    .font(AppTypography.numeral)
                    .foregroundStyle(AppColors.amber)
            }

            AppProgressBar(progress: achievement.progress, tint: AppColors.amber)

            Text(achievement.description)
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(AppSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.lg, style: .continuous)
                .fill(AppColors.amberSoft)
        )
        .accessibilityElement(children: .combine)
    }
}
