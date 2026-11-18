import SwiftUI

// MARK: - Model

/// One tile on the hunt board.
struct HuntTile: Identifiable, Equatable {
    let id: Int
    let letter: Character
    let form: GamesArabic.LetterForm
    let isTarget: Bool
    var isFound = false
    /// Set briefly after a wrong tap so the tile can flash and settle back.
    var isRejected = false

    var glyph: String { form.render(letter) }
}

/// 🔎 صيد الحروف — find one letter wearing all four of its shapes.
///
/// The educational point is the one Arabic makes and the Latin alphabet does
/// not: ع، عـ، ـعـ، ـع are the same letter. A child who has only ever met the
/// isolated form on a flashcard cannot read a word, because a word almost never
/// contains one. So the board deliberately mixes the four forms, and the
/// distractors are drawn from the letters that differ only by their dots —
/// ب ت ث ن، ج ح خ، د ذ، ر ز — which is where real reading mistakes come from.
@MainActor
final class LetterHuntModel: ObservableObject {

    enum Stage: Equatable {
        case intro
        case playing
        case finished
    }

    @Published private(set) var stage: Stage = .intro
    @Published var difficulty: GameDifficulty = .easy

    @Published private(set) var tiles: [HuntTile] = []
    @Published private(set) var target: Character = "ب"
    @Published private(set) var score = 0
    @Published private(set) var combo = 0
    @Published private(set) var round = 0
    @Published private(set) var secondsLeft: Double = 0
    @Published private(set) var result: GameResult?
    /// A short line under the board — "ممتاز!"، "انتبه للنقاط" — cleared on the
    /// next tap so it never becomes wallpaper.
    @Published private(set) var flash: String?

    private var ticker: Task<Void, Never>?
    private var totalSeconds: Double = 60

    // MARK: - Tuning

    /// Letters that differ only by dots or by a small stroke. Filling a board
    /// with these is what turns "spot the shape" into "read carefully".
    private static let confusables: [[Character]] = [
        ["ب", "ت", "ث", "ن", "ي"],
        ["ج", "ح", "خ"],
        ["د", "ذ"],
        ["ر", "ز"],
        ["س", "ش"],
        ["ص", "ض"],
        ["ط", "ظ"],
        ["ع", "غ"],
        ["ف", "ق"],
    ]

    private var tileCount: Int {
        switch difficulty {
        case .easy:   return 12
        case .medium: return 16
        case .hard:   return 20
        }
    }

    private var seconds: Double {
        switch difficulty {
        case .easy:   return 75
        case .medium: return 60
        case .hard:   return 45
        }
    }

    /// The shapes a round is allowed to use.
    ///
    /// Easy stays with the two forms a child meets first — the letter alone and
    /// the letter ending a word. Introducing all four at once to a six-year-old
    /// makes the board unreadable rather than challenging.
    private var forms: [GamesArabic.LetterForm] {
        switch difficulty {
        case .easy:   return [.isolated, .finalForm]
        case .medium: return GamesArabic.LetterForm.allCases
        case .hard:   return GamesArabic.LetterForm.allCases
        }
    }

    // MARK: - Round lifecycle

    func start() {
        score = 0
        combo = 0
        round = 0
        flash = nil
        result = nil
        totalSeconds = seconds
        secondsLeft = seconds
        stage = .playing
        deal()
        startTicking()
    }

    func exitToIntro() {
        ticker?.cancel()
        ticker = nil
        stage = .intro
    }

    deinit { ticker?.cancel() }

    private func deal() {
        round += 1

        target = Self.targets(for: difficulty).randomElement() ?? "ب"

        let targetCount = Int.random(in: 3...min(6, tileCount / 3 + 3))
        let distractorPool = Self.distractors(for: target)

        var built: [HuntTile] = []
        for index in 0..<tileCount {
            let isTarget = index < targetCount
            let letter = isTarget
                ? target
                : (distractorPool.randomElement() ?? "م")
            built.append(
                HuntTile(
                    id: index,
                    letter: letter,
                    form: forms.randomElement() ?? .isolated,
                    isTarget: isTarget
                )
            )
        }
        tiles = built.shuffled()
    }

    /// The letters a round is allowed to hunt.
    ///
    /// ا is excluded at every level. Its four "forms" are one vertical stroke,
    /// so a round hunting it shows a child four identical marks and teaches
    /// nothing about letter shape — the entire point of the game. It stays on
    /// the board as a distractor, where being hard to tell apart is useful.
    ///
    /// Easy goes further and hunts only the letters that *join* to the letter
    /// after them, because those are the ones whose initial, medial, and final
    /// shapes actually look different. د ذ ر ز و never join leftward, so their
    /// forms are two near-identical shapes — fine as filler, useless as a first
    /// lesson.
    static func targets(for difficulty: GameDifficulty) -> [Character] {
        let withoutAlef = GamesArabic.alphabet.filter { $0 != "ا" }
        guard difficulty == .easy else { return withoutAlef }
        return withoutAlef.filter { !GamesArabic.nonConnecting.contains($0) }
    }

    /// Letters to fill the board with: the target's look-alikes first, topped up
    /// with the rest of the alphabet so the board is not all near-misses.
    static func distractors(for target: Character) -> [Character] {
        let family = confusables.first { $0.contains(target) }?.filter { $0 != target } ?? []
        let others = GamesArabic.alphabet.filter { $0 != target && !family.contains($0) }
        // Weighted: each look-alike appears three times in the pool, so a random
        // draw lands on one about half the time.
        return family + family + family + others
    }

    var remainingTargets: Int {
        tiles.filter { $0.isTarget && !$0.isFound }.count
    }

    var timeFraction: Double {
        totalSeconds > 0 ? secondsLeft / totalSeconds : 0
    }

    // MARK: - Play

    func tap(_ tile: HuntTile) {
        guard stage == .playing,
              let index = tiles.firstIndex(where: { $0.id == tile.id }),
              !tiles[index].isFound,
              !tiles[index].isRejected
        else { return }

        if tiles[index].isTarget {
            tiles[index].isFound = true
            combo += 1
            // The combo is the whole reason to keep scanning instead of tapping
            // hopefully: a run of five clean taps is worth more than five lucky
            // ones spread across the round.
            score += (10 + min(combo, 5) * 2) * difficulty.scoreMultiplier
            flash = combo >= 3 ? "متتالية ×\(combo.arabicCount)! 🔥" : nil
            GamesFeedback.play(.correct)

            if remainingTargets == 0 {
                // Clearing a board buys time. Without it the game is one fixed
                // round; with it, a child who is good at this gets to keep
                // playing, which is the reward that actually works.
                secondsLeft = min(secondsLeft + 6, totalSeconds)
                score += 15 * difficulty.scoreMultiplier
                flash = "لوحة كاملة! +٦ ثوانٍ ⏱️"
                deal()
            }
        } else {
            combo = 0
            score = max(0, score - 5)
            tiles[index].isRejected = true
            flash = "هذا حرف \(tiles[index].letter) — انتبه للنقاط"
            GamesFeedback.play(.wrong)

            // Clears itself so a mis-tap costs a moment, not a tile.
            let rejectedId = tile.id
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 550_000_000)
                guard let self,
                      let position = self.tiles.firstIndex(where: { $0.id == rejectedId })
                else { return }
                self.tiles[position].isRejected = false
            }
        }
    }

    // MARK: - Clock

    private func startTicking() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let self, self.stage == .playing else { return }
                self.secondsLeft = max(0, self.secondsLeft - 0.1)
                if self.secondsLeft <= 0 { self.finish() }
            }
        }
    }

    private func finish() {
        ticker?.cancel()
        ticker = nil

        // Scored against what a good round looks like at this level rather than
        // against a fixed number, so صعب is not quietly the only way to three
        // stars.
        let par = Double(120 * difficulty.scoreMultiplier)
        let stars = gamesStars(forFraction: Double(score) / par)
        result = GameResult(
            didWin: score > 0,
            score: score,
            stars: stars,
            detail: "صدت \(round.arabicCounted(singular: "لوحة واحدة", dual: "لوحتين", plural: "لوحات", accusative: "لوحة")) في هذه الجولة. كل حرف له أربعة أشكال — وأنت تعرفها الآن!",
            nextLevelPrompt: stars == 3 ? difficulty.harder.map { "جاهز لمستوى \($0.title)؟" } : nil
        )
        stage = .finished
        GamesFeedback.play(score > 0 ? .win : .lose)
    }
}

// MARK: - View

struct LetterHuntGameView: View {
    @StateObject private var model = LetterHuntModel()
    @EnvironmentObject private var progress: GamesProgress
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        GameShell(game: .letterHunt, subtitle: subtitle) {
            if model.stage == .playing {
                GameHUDChip(
                    icon: AppIcons.star,
                    value: model.score.arabicCount,
                    tint: AppColors.amber,
                    label: "النقاط"
                )
            }
        } content: {
            switch model.stage {
            case .intro:    intro
            case .playing:  board
            case .finished: finished
            }
        }
    }

    private var subtitle: String? {
        model.stage == .playing
            ? "ابحث عن \(String(model.target)) — بقي \(model.remainingTargets.arabicCount)"
            : nil
    }

    private var intro: some View {
        GameIntroPanel(
            game: .letterHunt,
            difficulty: $model.difficulty,
            bestScore: progress.bestScore(for: .letterHunt),
            stars: progress.stars(for: .letterHunt),
            onStart: { model.start() }
        )
    }

    // MARK: - Board

    private var board: some View {
        VStack(spacing: AppSpacing.md) {
            targetCard

            GameTimerBar(remaining: model.timeFraction)
                .padding(.horizontal, AppSpacing.screenMargin)

            if let flash = model.flash {
                Text(flash)
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.teal)
                    .transition(.opacity)
            }

            GeometryReader { geometry in
                let columns = geometry.size.width > 500 ? 5 : 4
                let rows = Int(ceil(Double(model.tiles.count) / Double(columns)))
                // A twelve-tile board on a fixed tile height leaves the bottom
                // half of the screen empty, which reads as a game that failed to
                // load. Growing the tiles to fill the space also makes them
                // easier to hit, which is the same fix twice.
                let available = geometry.size.height
                    - AppSpacing.sm * CGFloat(max(rows - 1, 0))
                let height = min(
                    max(available / CGFloat(max(rows, 1)), AppSpacing.minTouchTarget),
                    108
                )

                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(), spacing: AppSpacing.sm),
                        count: columns
                    ),
                    spacing: AppSpacing.sm
                ) {
                    ForEach(model.tiles) { tile in
                        HuntTileView(tile: tile, height: height) { model.tap(tile) }
                    }
                }
                .padding(.horizontal, AppSpacing.screenMargin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .padding(.top, AppSpacing.sm)
        .padding(.bottom, AppSpacing.md)
    }

    /// The letter being hunted, shown in every shape it can take on the board.
    ///
    /// A child who has only been shown the isolated form spends the round
    /// looking for that one shape and misses the rest. Showing all of them here
    /// makes the lesson explicit instead of hiding it inside the puzzle.
    private var targetCard: some View {
        VStack(spacing: AppSpacing.sm) {
            Text(String(model.target))
                .font(GamesTypography.target)
                .foregroundStyle(GamesPalette.huntAccent)

            HStack(spacing: AppSpacing.md) {
                ForEach(GamesArabic.LetterForm.allCases) { form in
                    Text(form.render(model.target))
                        .font(AppTypography.bodyEmphasis)
                        .foregroundStyle(AppColors.inkSoft)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("أشكال الحرف الأربعة"))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, AppSpacing.sm)
        .padding(.horizontal, AppSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.lg, style: .continuous)
                .fill(GamesPalette.huntFill)
        )
        .padding(.horizontal, AppSpacing.screenMargin)
    }

    // MARK: - Finished

    @ViewBuilder
    private var finished: some View {
        if let result = model.result {
            ZStack {
                GameOverPanel(
                    game: .letterHunt,
                    result: result,
                    onReplay: { model.start() },
                    onExit: { dismiss() }
                )
                if result.stars >= 2 { GameConfetti() }
            }
            .onAppear {
                progress.record(.letterHunt, score: result.score, stars: result.stars)
            }
        }
    }
}

/// One tappable letter.
private struct HuntTileView: View {
    let tile: HuntTile
    var height: CGFloat = AppSpacing.minTouchTarget + AppSpacing.sm
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Text(tile.glyph)
                .font(GamesTypography.tile)
                .foregroundStyle(foreground)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .background(
                    RoundedRectangle(cornerRadius: AppCornerRadius.md, style: .continuous)
                        .fill(background)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: AppCornerRadius.md, style: .continuous)
                        .strokeBorder(
                            tile.isFound ? Color.clear : AppColors.border, lineWidth: 1.5
                        )
                )
                .scaleEffect(tile.isFound ? 0.9 : (tile.isRejected ? 1.06 : 1))
        }
        .buttonStyle(.plain)
        // See the note in مغامرة الحركات: a found tile is green *because* it was
        // found, and `disabled` would fade the confirmation.
        .allowsHitTesting(!tile.isFound)
        .appAnimation(AppMotion.settle, value: tile.isFound, reduceMotion: reduceMotion)
        .appAnimation(AppMotion.settle, value: tile.isRejected, reduceMotion: reduceMotion)
        .accessibilityLabel(Text(String(tile.letter)))
        .accessibilityValue(Text(tile.isFound ? "تم" : tile.form.title))
    }

    private var background: Color {
        if tile.isFound { return GamesPalette.exact }
        if tile.isRejected { return GamesPalette.present }
        return AppColors.surface
    }

    private var foreground: Color {
        tile.isFound || tile.isRejected ? AppColors.onBrand : AppColors.ink
    }
}
