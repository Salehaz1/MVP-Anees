import SwiftUI

// MARK: - Base card

/// The standard Anees surface: rounded, softly shadowed, resting on the cream page.
struct CardModifier: ViewModifier {
    var padding: CGFloat = AppSpacing.md
    var cornerRadius: CGFloat = AppCornerRadius.lg
    var shadow: AppShadow = .soft
    var fill: Color = AppColors.surface

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(fill)
            )
            .appShadow(shadow)
    }
}

extension View {
    /// Wraps content in the standard Anees card surface.
    func appCard(
        padding: CGFloat = AppSpacing.md,
        cornerRadius: CGFloat = AppCornerRadius.lg,
        shadow: AppShadow = .soft,
        fill: Color = AppColors.surface
    ) -> some View {
        modifier(CardModifier(
            padding: padding,
            cornerRadius: cornerRadius,
            shadow: shadow,
            fill: fill
        ))
    }
}

// MARK: - Learning modules

/// The six learning modules, plus the future voice buddy.
///
/// Modelling these as a type rather than loose strings means a module's colour,
/// icon, and label can never drift apart across the home grid, the parent
/// dashboard, and the progress screens.
enum LearningModule: String, CaseIterable, Identifiable {
    case reading
    case writing
    case pronunciation
    case handwriting
    case game
    case story
    case voiceBuddy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .reading: return "رفيق القراءة"
        case .writing: return "مصحح الكتابة"
        case .pronunciation: return "محسن النطق"
        case .handwriting: return "مقيم الخط"
        case .game: return "لعبة الكلمات"
        case .story: return "اصنع قصتك"
        case .voiceBuddy: return "صديقي الصوتي"
        }
    }

    var subtitle: String {
        switch self {
        case .reading: return "اقرأ وافهم"
        case .writing: return "حسّن إملاءك"
        case .pronunciation: return "تحدث بوضوح"
        case .handwriting: return "حسّن خطك"
        case .game: return "تحدَّ وتعلّم"
        case .story: return "خيالك بلا حدود"
        case .voiceBuddy: return "محادثات صوتية تفاعلية"
        }
    }

    var icon: String {
        switch self {
        case .reading: return AppIcons.reading
        case .writing: return AppIcons.writing
        case .pronunciation: return AppIcons.pronunciation
        case .handwriting: return AppIcons.handwriting
        case .game: return AppIcons.game
        case .story: return AppIcons.story
        case .voiceBuddy: return AppIcons.voiceBuddy
        }
    }

    var fill: Color {
        switch self {
        case .reading: return AppColors.readingFill
        case .writing: return AppColors.writingFill
        case .pronunciation: return AppColors.pronunciationFill
        case .handwriting: return AppColors.handwritingFill
        case .game: return AppColors.gameFill
        case .story: return AppColors.storyFill
        case .voiceBuddy: return AppColors.lockedFill
        }
    }

    var accent: Color {
        switch self {
        case .reading: return AppColors.readingAccent
        case .writing: return AppColors.writingAccent
        case .pronunciation: return AppColors.pronunciationAccent
        case .handwriting: return AppColors.handwritingAccent
        case .game: return AppColors.gameAccent
        case .story: return AppColors.storyAccent
        case .voiceBuddy: return AppColors.lockedAccent
        }
    }

    /// The six shipping modules, in home-screen order. Excludes `voiceBuddy`,
    /// which renders separately as a locked "قريبًا" tile.
    /// What the home grid offers.
    ///
    /// `reading` is built and its endpoints are live, but it is not offered —
    /// اصنع قصتك covers the same ground for the child and shares the passage
    /// composition underneath. `voiceBuddy` is unbuilt and no longer shown as a
    /// coming-soon tile; a locked card teaches a child to keep tapping
    /// something that never opens.
    static var available: [LearningModule] {
        [.writing, .game, .story, .pronunciation, .handwriting]
    }
}

// MARK: - Activity card

/// A learning-module tile for the home grid.
///
/// Pastel fill, no shadow, glyph above the label — the mockup's pattern. The
/// pale fill does the work a shadow would, so these read as flat coloured tiles
/// on cream rather than floating white cards.
struct ActivityCard: View {
    let module: LearningModule
    var isLocked: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                HStack {
                    Image(systemName: module.icon)
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(isLocked ? AppColors.lockedAccent : module.accent)

                    Spacer(minLength: 0)

                    if isLocked {
                        Text("قريبًا")
                            .font(AppTypography.caption)
                            .foregroundStyle(AppColors.inkSoft)
                            .padding(.horizontal, AppSpacing.sm)
                            .padding(.vertical, AppSpacing.xs)
                            .background(Capsule().fill(AppColors.surface))
                    }
                }

                Spacer(minLength: AppSpacing.md)

                Text(module.title)
                    .font(AppTypography.bodyEmphasis)
                    .foregroundStyle(AppColors.ink)

                Text(module.subtitle)
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.inkSoft)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 124, alignment: .topLeading)
        }
        .buttonStyle(TileButtonStyle(fill: isLocked ? AppColors.lockedFill : module.fill))
        .disabled(isLocked)
        .accessibilityLabel(Text("\(module.title). \(module.subtitle)"))
        .accessibilityHint(Text(isLocked ? "قريبًا" : "افتح النشاط"))
    }
}

/// Press behaviour for flat pastel tiles.
struct TileButtonStyle: ButtonStyle {
    let fill: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(AppSpacing.md)
            .background(
                RoundedRectangle(cornerRadius: AppCornerRadius.lg, style: .continuous)
                    .fill(fill)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .appAnimation(AppMotion.settle, value: configuration.isPressed, reduceMotion: reduceMotion)
            .contentShape(Rectangle())
    }
}

/// Press behaviour for white cards that lift off the page.
struct CardButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .appCard(padding: AppSpacing.md, shadow: configuration.isPressed ? .soft : .medium)
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .appAnimation(AppMotion.settle, value: configuration.isPressed, reduceMotion: reduceMotion)
            .contentShape(Rectangle())
    }
}

// MARK: - Streak card

/// The coral hero card on the home screen: streak count, level progress, and
/// what's left to finish.
struct StreakCard: View {
    let streakDays: Int
    /// 0...1
    let progress: Double
    let remainingText: String

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack {
                Text(streakDays.arabicConsecutiveDays)
                    .font(AppTypography.bodyEmphasis)
                    .foregroundStyle(AppColors.onBrand)

                Image(systemName: AppIcons.streak)
                    .foregroundStyle(AppColors.amber)

                Spacer(minLength: 0)

                Text("\(Int(min(max(progress, 0), 1) * 100))%")
                    .font(AppTypography.bodyEmphasis)
                    .foregroundStyle(AppColors.onBrand)
            }

            AppProgressBar(
                progress: progress,
                tint: AppColors.onBrand,
                track: AppColors.onBrand.opacity(0.3)
            )

            Text(remainingText)
                .font(AppTypography.caption)
                .foregroundStyle(AppColors.onBrand.opacity(0.9))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(padding: AppSpacing.md, fill: AppColors.coral)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Tip card

/// The calm mint panel used for daily tips and other non-actionable guidance.
struct TipCard: View {
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            Text(title)
                .font(AppTypography.bodyEmphasis)
                .foregroundStyle(AppColors.ink)

            Text(message)
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.inkSoft)
                .lineSpacing(AppTypography.lineSpacing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.lg, style: .continuous)
                .fill(AppColors.mint)
        )
    }
}

// MARK: - Stat card

/// A single number with a label — points, streak days, completed stories.
/// Used across the home screen and the parent dashboard.
struct StatCard: View {
    let value: String
    let label: String
    let caption: String?
    let icon: String
    let accent: Color

    init(
        value: String,
        label: String,
        caption: String? = nil,
        icon: String,
        accent: Color
    ) {
        self.value = value
        self.label = label
        self.caption = caption
        self.icon = icon
        self.accent = accent
    }

    var body: some View {
        VStack(spacing: AppSpacing.xs) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(accent)

            Text(value)
                .font(AppTypography.numeral)
                .foregroundStyle(AppColors.ink)

            Text(label)
                .font(AppTypography.caption)
                .foregroundStyle(AppColors.inkSoft)
                .multilineTextAlignment(.center)

            if let caption {
                Text(caption)
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.inkFaint)
            }
        }
        .frame(maxWidth: .infinity)
        .appCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(label): \(value)"))
    }
}

// MARK: - Progress bar

/// Rounded progress track.
///
/// Fills from the **leading** edge, which is the right edge in Arabic. The
/// `ZStack(alignment: .leading)` resolves per layout direction, so this reads
/// correctly in RTL without a mirrored code path.
struct AppProgressBar: View {
    /// Clamped to 0...1.
    let progress: Double
    var tint: Color = AppColors.coral
    var track: Color = AppColors.backgroundAlt
    var height: CGFloat = 10

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule()
                    .fill(tint)
                    .frame(width: geometry.size.width * clamped)
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel(Text("التقدم"))
        .accessibilityValue(Text("\(Int(clamped * 100)) بالمئة"))
    }

    private var clamped: Double {
        min(max(progress, 0), 1)
    }
}
