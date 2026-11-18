import SwiftUI

// MARK: - Model

/// One card on the memory board.
struct MemoryCard: Identifiable, Equatable {
    enum Face: Equatable {
        /// The written word.
        case word(String)
        /// The picture that means it.
        case picture(String)
    }

    let id: Int
    /// Which word this card belongs to. Two cards match when these agree.
    let wordId: String
    let face: Face
    var isFaceUp = false
    var isMatched = false

    var glyph: String {
        switch face {
        case .word(let text):     return text
        case .picture(let emoji): return emoji
        }
    }

    var isPicture: Bool {
        if case .picture = face { return true }
        return false
    }
}

/// 🃏 ذاكرة الكلمات — pair each written word with what it means.
///
/// A plain matching game pairs a picture with the same picture, which trains
/// memory and nothing else. Pairing a *word* with a picture makes every
/// successful match an act of reading: the child cannot match تمساح to 🐊
/// without decoding تمساح. The memory load is the game; the reading is the
/// point.
@MainActor
final class WordMemoryModel: ObservableObject {

    enum Stage: Equatable {
        case intro
        case playing
        case finished
    }

    @Published private(set) var stage: Stage = .intro
    @Published var difficulty: GameDifficulty = .easy

    @Published private(set) var cards: [MemoryCard] = []
    @Published private(set) var moves = 0
    @Published private(set) var matched = 0
    @Published private(set) var result: GameResult?
    /// The word just matched, shown under the board so the pairing is named
    /// rather than only rewarded.
    @Published private(set) var lastMatch: GamesWord?

    /// True while two wrong cards are on their way back down. Blocks taps, so a
    /// fast tapper cannot flip a third card and desync the board.
    private var isResolving = false
    private var words: [GamesWord] = []

    var pairs: Int {
        switch difficulty {
        case .easy:   return 4
        case .medium: return 6
        case .hard:   return 8
        }
    }

    /// A perfect round is one move per pair. Twice that still earns two stars —
    /// the bands are set where a seven-year-old actually plays.
    private var parMoves: Int { pairs * 2 }

    // MARK: - Lifecycle

    func start() {
        moves = 0
        matched = 0
        result = nil
        lastMatch = nil
        isResolving = false

        // Short words at easy: a four-year-old word is easier to hold in mind
        // while hunting for its picture.
        let range: ClosedRange<Int> = difficulty == .easy ? 3...4 : 3...6
        words = Array(GamesWordBank.words(lengthIn: range).shuffled().prefix(pairs))

        var built: [MemoryCard] = []
        for (index, word) in words.enumerated() {
            built.append(MemoryCard(id: index * 2, wordId: word.id, face: .word(word.text)))
            built.append(MemoryCard(id: index * 2 + 1, wordId: word.id, face: .picture(word.emoji)))
        }
        cards = built.shuffled()
        stage = .playing
    }

    func exitToIntro() { stage = .intro }

    // MARK: - Play

    private var faceUpUnmatched: [Int] {
        cards.indices.filter { cards[$0].isFaceUp && !cards[$0].isMatched }
    }

    func flip(_ card: MemoryCard) {
        guard stage == .playing, !isResolving,
              let index = cards.firstIndex(where: { $0.id == card.id }),
              !cards[index].isFaceUp, !cards[index].isMatched
        else { return }

        cards[index].isFaceUp = true
        GamesFeedback.play(.tap)

        let open = faceUpUnmatched
        guard open.count == 2 else { return }

        moves += 1
        let (first, second) = (open[0], open[1])

        if cards[first].wordId == cards[second].wordId {
            cards[first].isMatched = true
            cards[second].isMatched = true
            matched += 1
            lastMatch = words.first { $0.id == cards[first].wordId }
            GamesFeedback.play(.correct)

            if matched == pairs { finish() }
        } else {
            isResolving = true
            GamesFeedback.play(.wrong)
            // Long enough to read the pair that did not match — which is where
            // the next match is actually learned — and short enough not to stall
            // the game.
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 900_000_000)
                guard let self else { return }
                self.cards[first].isFaceUp = false
                self.cards[second].isFaceUp = false
                self.isResolving = false
            }
        }
    }

    private func finish() {
        let efficiency = Double(parMoves) / Double(max(moves, 1))
        let stars = gamesStars(forFraction: min(efficiency, 1))
        // Every pair pays, and a tidy round pays more. Score never goes
        // negative: a child who brute-forces the board still finishes with
        // something.
        let score = max(
            10,
            (pairs * 25 - max(0, moves - parMoves) * 4) * difficulty.scoreMultiplier
        )
        result = GameResult(
            didWin: true,
            score: score,
            stars: stars,
            detail: "جمعت \(pairs.arabicCounted(singular: "زوجًا", dual: "زوجين", plural: "أزواج", accusative: "زوجًا")) في \(moves.arabicCounted(singular: "محاولة واحدة", dual: "محاولتين", plural: "محاولات", accusative: "محاولة")). قرأت كل كلمة قبل أن تطابقها!",
            nextLevelPrompt: stars == 3 ? difficulty.harder.map { "جرّب مستوى \($0.title) — بطاقات أكثر" } : nil
        )
        stage = .finished
        GamesFeedback.play(.win)
    }
}

// MARK: - View

struct WordMemoryGameView: View {
    @StateObject private var model = WordMemoryModel()
    @EnvironmentObject private var progress: GamesProgress
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        GameShell(game: .memory, subtitle: subtitle) {
            if model.stage == .playing {
                GameHUDChip(
                    icon: GamesIcons.taps,
                    value: model.moves.arabicCount,
                    tint: GamesPalette.memoryAccent,
                    label: "المحاولات"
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
            ? "\(model.matched.arabicCount) من \(model.pairs.arabicCount) أزواج"
            : nil
    }

    private var intro: some View {
        GameIntroPanel(
            game: .memory,
            difficulty: $model.difficulty,
            bestScore: progress.bestScore(for: .memory),
            stars: progress.stars(for: .memory),
            onStart: { model.start() }
        )
    }

    // MARK: - Board

    private var board: some View {
        VStack(spacing: AppSpacing.md) {
            GeometryReader { geometry in
                // Always four columns. Every board is an even number of cards —
                // 8, 12, or 16 — so four fills every row exactly, where three
                // left the eight-card board as 3 + 3 + 2 with a hole in the
                // corner. Four is also the widest a card can be on a small phone
                // and still show a six-letter word.
                let rows = Int(ceil(Double(model.cards.count) / 4.0))
                let available = geometry.size.height
                    - AppSpacing.sm * CGFloat(max(rows - 1, 0))
                // Height follows the card's own width, so a card keeps looking
                // like a card on every board size and every device — rather than
                // a fixed height that leaves the eight-card board as eight small
                // squares adrift in an empty screen. The row budget still wins
                // when there are four rows to fit.
                let cardWidth = (geometry.size.width
                    - AppSpacing.screenMargin * 2
                    - AppSpacing.sm * 3) / 4
                let height = min(
                    max(cardWidth * 1.5, 72),
                    max(available / CGFloat(max(rows, 1)), 72)
                )

                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(), spacing: AppSpacing.sm),
                        count: 4
                    ),
                    spacing: AppSpacing.sm
                ) {
                    ForEach(model.cards) { card in
                        MemoryCardView(card: card, height: height) { model.flip(card) }
                    }
                }
                .padding(.horizontal, AppSpacing.screenMargin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }

            if let match = model.lastMatch {
                GameHintBar(
                    emoji: match.emoji,
                    text: "\(match.vowelled) — \(match.hint)",
                    fill: AppColors.successSoft
                )
                .padding(.horizontal, AppSpacing.screenMargin)
                .padding(.bottom, AppSpacing.sm)
            }
        }
    }

    // MARK: - Finished

    @ViewBuilder
    private var finished: some View {
        if let result = model.result {
            ZStack {
                GameOverPanel(
                    game: .memory,
                    result: result,
                    onReplay: { model.start() },
                    onExit: { dismiss() }
                )
                if result.stars >= 2 { GameConfetti() }
            }
            .onAppear {
                progress.record(.memory, score: result.score, stars: result.stars)
            }
        }
    }
}

/// A card that turns over.
///
/// The flip is a real rotation rather than a cross-fade because a child needs to
/// believe the card had a back — that is what makes remembering *where* it was
/// feel worth doing. The face is counter-rotated so the word does not come out
/// mirrored, which in Arabic is not a subtle error.
private struct MemoryCardView: View {
    let card: MemoryCard
    var height: CGFloat = 82
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isRevealed: Bool { card.isFaceUp || card.isMatched }

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: AppCornerRadius.md, style: .continuous)
                    .fill(fill)
                    .overlay(
                        RoundedRectangle(cornerRadius: AppCornerRadius.md, style: .continuous)
                            .strokeBorder(border, lineWidth: 2)
                    )

                if isRevealed {
                    Text(card.glyph)
                        .font(card.isPicture ? GamesTypography.cardEmoji : GamesTypography.key)
                        .foregroundStyle(AppColors.ink)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .padding(.horizontal, AppSpacing.xs)
                        .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
                } else {
                    Text("؟")
                        .font(GamesTypography.tile)
                        .foregroundStyle(AppColors.inkFaint)
                }
            }
            .frame(height: height)
            .rotation3DEffect(
                .degrees(isRevealed ? 180 : 0),
                axis: (x: 0, y: 1, z: 0)
            )
            .opacity(card.isMatched ? 0.7 : 1)
        }
        .buttonStyle(.plain)
        // A face-up card must stay legible — it is the thing being memorised.
        .allowsHitTesting(!isRevealed)
        .appAnimation(AppMotion.transition, value: isRevealed, reduceMotion: reduceMotion)
        .accessibilityLabel(Text(isRevealed ? card.glyph : "بطاقة مقلوبة"))
        .accessibilityValue(Text(card.isMatched ? "تمت المطابقة" : ""))
        .accessibilityHint(Text(isRevealed ? "" : "اقلب البطاقة"))
    }

    private var fill: Color {
        if card.isMatched { return AppColors.successSoft }
        return isRevealed ? AppColors.surface : GamesPalette.tileBack
    }

    private var border: Color {
        card.isMatched ? AppColors.success : AppColors.border
    }
}
