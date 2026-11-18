import SwiftUI

/// 🎮 مجموعة الألعاب — the games hub.
///
/// A section rather than a seventh activity tile: the six games share a
/// progress record, a difficulty vocabulary, and a design kit, and putting them
/// behind one card keeps the home grid at the five tiles the design settled on
/// rather than growing to eleven.
///
/// It owns the `GamesProgress` object and hands it down, so a game never reaches
/// for global state and the hub's badges update the moment a round is recorded.
/// Nothing here touches `AppSession`, the API, or any existing screen.
struct GamesHubView: View {
    @Environment(\.dismiss) private var dismiss
    /// Owned by `GamesEntry` and passed in, so the card on the home screen and
    /// the hub read the same record — and the card's star count is already
    /// updated by the time the hub closes over it.
    @ObservedObject var progress: GamesProgress
    @State private var openGame: MiniGame?

    var body: some View {
        VStack(spacing: 0) {
            header

            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.lg) {
                    starBand
                    grid
                    footnote
                }
                .padding(.horizontal, AppSpacing.screenMargin)
                .padding(.top, AppSpacing.sm)
                .padding(.bottom, AppSpacing.xl)
            }
        }
        .background(AppColors.background)
        .gamesCover(item: $openGame) { game in
            GamesDestination(game: game)
                .environmentObject(progress)
                .aneesRightToLeft()
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: AppSpacing.md) {
            Button { dismiss() } label: { Image(systemName: AppIcons.close) }
                .buttonStyle(.appIcon(tint: AppColors.inkSoft))
                .accessibilityLabel(Text("إغلاق"))

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text("مجموعة الألعاب")
                    .font(AppTypography.headline)
                    .foregroundStyle(AppColors.ink)
                Text("العب وتعلّم — ست ألعاب في العربية")
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.inkSoft)
            }

            Spacer(minLength: 0)

            Button {
                progress.isHapticsOn.toggle()
                // Fires *after* the toggle, so turning it back on confirms
                // itself in the channel it just switched on.
                GamesFeedback.play(.tap)
            } label: {
                Image(systemName: progress.isHapticsOn
                      ? GamesIcons.haptics
                      : GamesIcons.hapticsOff)
            }
            .buttonStyle(.appIcon(
                tint: progress.isHapticsOn ? GamesPalette.hubAccent : AppColors.inkFaint
            ))
            .accessibilityLabel(Text("الاهتزاز"))
            .accessibilityValue(Text(progress.isHapticsOn ? "مفعّل" : "متوقف"))
        }
        .padding(.horizontal, AppSpacing.screenMargin)
        .padding(.vertical, AppSpacing.md)
    }

    // MARK: - Stars

    /// Total stars, as a bar rather than a number alone.
    ///
    /// It is the only thing in the section that spans all six games, which makes
    /// it the reason to open the seventh one — a child with fourteen of eighteen
    /// stars can see exactly what is missing.
    private var starBand: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack {
                HStack(spacing: AppSpacing.xs) {
                    Image(systemName: AppIcons.star)
                        .foregroundStyle(AppColors.amber)
                    Text("\(progress.totalStars.arabicCount) من \(progress.possibleStars.arabicCount) نجمة")
                        .font(AppTypography.bodyEmphasis)
                        .foregroundStyle(AppColors.onBrand)
                }

                Spacer(minLength: 0)

                Text(bandMood)
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.onBrand.opacity(0.9))
            }

            AppProgressBar(
                progress: progress.possibleStars > 0
                    ? Double(progress.totalStars) / Double(progress.possibleStars)
                    : 0,
                tint: AppColors.onBrand,
                track: AppColors.onBrand.opacity(0.3)
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(padding: AppSpacing.md, fill: GamesPalette.hubAccent)
        .accessibilityElement(children: .combine)
    }

    private var bandMood: String {
        switch progress.totalStars {
        case 0:      return "ابدأ أول لعبة! ✨"
        case 1..<6:  return "بداية جميلة"
        case 6..<12: return "أنت تتقدّم بسرعة 🔥"
        case 12..<18: return "قريب من النهاية!"
        default:     return "أكملت كل النجوم! 🏆"
        }
    }

    // MARK: - Grid

    private var grid: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            SectionHeader(title: "اختر لعبتك")

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: AppSpacing.md),
                    GridItem(.flexible(), spacing: AppSpacing.md),
                ],
                spacing: AppSpacing.md
            ) {
                ForEach(MiniGame.allCases) { game in
                    GameHubCard(
                        game: game,
                        stars: progress.stars(for: game),
                        isNew: progress.isUnplayed(game)
                    ) {
                        GamesFeedback.play(.tap)
                        openGame = game
                    }
                }
            }
            // `revision` ticks when a round is recorded, and `progress` is an
            // ObservedObject — so that alone re-evaluates this body and the star
            // rows re-read their counts. An `.id(revision)` here would work too,
            // and would throw the whole grid away to do it.
        }
    }

    private var footnote: some View {
        GameHintBar(
            emoji: "💡",
            text: "كل لعبة فيها ثلاثة مستويات. ابدأ بالسهل، ثم ارفع المستوى عندما تجمع ثلاث نجوم.",
            fill: AppColors.mint
        )
    }
}

/// A game's tile in the hub.
///
/// Follows `ActivityCard`'s pattern — pastel fill, no shadow, glyph above the
/// label — so the section looks like part of Anees rather than a guest inside
/// it. It adds the one thing an activity tile has no use for: the stars already
/// earned, which is what makes the grid worth coming back to.
struct GameHubCard: View {
    let game: MiniGame
    let stars: Int
    let isNew: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                HStack(alignment: .top) {
                    Text(game.emoji).font(GamesTypography.hubEmoji)

                    Spacer(minLength: 0)

                    if isNew {
                        Text("جديد")
                            .font(AppTypography.caption)
                            .foregroundStyle(game.accent)
                            .padding(.horizontal, AppSpacing.sm)
                            .padding(.vertical, AppSpacing.xs)
                            .background(Capsule().fill(AppColors.surface))
                    }
                }

                Spacer(minLength: AppSpacing.sm)

                Text(game.title)
                    .font(AppTypography.bodyEmphasis)
                    .foregroundStyle(AppColors.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Text(game.subtitle)
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.inkSoft)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                starRow
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 150, alignment: .topLeading)
        }
        .buttonStyle(TileButtonStyle(fill: game.fill))
        .accessibilityLabel(Text("\(game.title). \(game.subtitle)"))
        .accessibilityValue(Text(stars > 0 ? "\(stars.arabicCount) نجوم" : "لم تُلعب بعد"))
        .accessibilityHint(Text("افتح اللعبة"))
    }

    /// Three small stars, always three — an empty star is a goal, and hiding it
    /// removes the reason to replay.
    private var starRow: some View {
        HStack(spacing: AppSpacing.xs) {
            ForEach(0..<3, id: \.self) { index in
                Image(systemName: AppIcons.star)
                    .font(AppTypography.icon(.small))
                    .foregroundStyle(index < stars ? AppColors.amber : GamesPalette.starEmpty)
            }
        }
        .accessibilityHidden(true)
    }
}
