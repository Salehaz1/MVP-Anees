import SwiftUI

// MARK: - Model

/// 🎈 أنقذ البالون — guess the hidden word one letter at a time.
///
/// This is the project's Hangman prototype, reskinned. The mechanic is worth
/// keeping — guessing letters against a category clue is real spelling practice
/// — but drawing a child a gallows, limb by limb, for spelling badly is not
/// something this app should do. A balloon losing air says the same thing about
/// running out of chances and says nothing at all about the child.
///
/// Letters are matched on their folded form (`GamesArabic.fold`), so tapping ا
/// uncovers أ. A seven-year-old who knows the word should not lose a life to
/// where the hamza sits.
@MainActor
final class BalloonRescueModel: ObservableObject {

    enum Stage: Equatable {
        case intro
        case playing
        case finished
    }

    /// How the current word ended, if it has.
    enum WordOutcome: Equatable {
        case guessing
        case saved
        case landed
    }

    @Published private(set) var stage: Stage = .intro
    @Published var difficulty: GameDifficulty = .easy

    @Published private(set) var word: GamesWord?
    @Published private(set) var guessed: Set<Character> = []
    @Published private(set) var livesLeft = 6
    @Published private(set) var outcome: WordOutcome = .guessing

    @Published private(set) var score = 0
    @Published private(set) var saved = 0
    @Published private(set) var wordNumber = 0
    @Published private(set) var result: GameResult?
    /// Set when the child asks for the opening letter.
    @Published private(set) var usedHint = false

    static let wordsPerRound = 5

    private var queue: [GamesWord] = []

    var maxLives: Int {
        switch difficulty {
        case .easy:   return 7
        case .medium: return 6
        case .hard:   return 5
        }
    }

    private var lengthRange: ClosedRange<Int> {
        switch difficulty {
        case .easy:   return 3...4
        case .medium: return 4...5
        case .hard:   return 5...6
        }
    }

    // MARK: - Lifecycle

    func start() {
        score = 0
        saved = 0
        wordNumber = 0
        result = nil
        queue = Array(
            GamesWordBank.words(lengthIn: lengthRange).shuffled().prefix(Self.wordsPerRound)
        )
        stage = .playing
        nextWord()
    }

    func exitToIntro() { stage = .intro }

    private func nextWord() {
        guard let upcoming = queue.popLast() else {
            finish()
            return
        }
        wordNumber += 1
        word = upcoming
        guessed = []
        livesLeft = maxLives
        outcome = .guessing
        usedHint = false
    }

    // MARK: - Board state

    /// The word as it currently shows: revealed letters, blanks for the rest.
    var revealed: [String] {
        guard let word else { return [] }
        return word.letters.map { letter in
            guessed.contains(GamesArabic.fold(letter)) ? String(letter) : ""
        }
    }

    /// True once every letter of the word has been uncovered.
    private var isComplete: Bool {
        guard let word else { return false }
        return word.letters.allSatisfy { guessed.contains(GamesArabic.fold($0)) }
    }

    func state(of letter: Character) -> GameArabicKeyboard.KeyState {
        guard guessed.contains(letter) else { return .untouched }
        guard let word else { return .absent }
        return GamesArabic.word(word.text, contains: letter) ? .exact : .absent
    }

    var livesFraction: Double {
        maxLives > 0 ? Double(livesLeft) / Double(maxLives) : 0
    }

    // MARK: - Play

    func guess(_ letter: Character) {
        guard stage == .playing, outcome == .guessing, let word,
              !guessed.contains(letter)
        else { return }

        guessed.insert(letter)

        if GamesArabic.word(word.text, contains: letter) {
            GamesFeedback.play(.correct)
            if isComplete { saveWord() }
        } else {
            livesLeft -= 1
            GamesFeedback.play(.wrong)
            if livesLeft <= 0 { landWord() }
        }
    }

    /// Reveals the first letter. Costs a life rather than points, so the cost is
    /// visible in the same currency the game is played in.
    func revealFirstLetter() {
        guard stage == .playing, outcome == .guessing, let word, !usedHint,
              let first = word.letters.first
        else { return }

        usedHint = true
        livesLeft = max(1, livesLeft - 1)
        guessed.insert(GamesArabic.fold(first))
        GamesFeedback.play(.tap)
        if isComplete { saveWord() }
    }

    private func saveWord() {
        outcome = .saved
        saved += 1
        // Lives left are the margin, and the margin is what is worth playing
        // for. A word saved on the last puff still counts.
        score += (25 + livesLeft * 8) * difficulty.scoreMultiplier
        GamesFeedback.play(.win)
    }

    private func landWord() {
        outcome = .landed
        GamesFeedback.play(.lose)
    }

    /// Moves on. A landed balloon does not end the round — the next word starts
    /// with a full balloon, because ending a session on one bad word is how a
    /// child decides a game is not for them.
    func advance() {
        if wordNumber >= Self.wordsPerRound {
            finish()
        } else {
            nextWord()
        }
    }

    private func finish() {
        word = nil
        let points = score.arabicCounted(
            singular: "نقطة", dual: "نقطتان", plural: "نقاط", accusative: "نقطة"
        )
        let stars = gamesStars(forFraction: Double(saved) / Double(Self.wordsPerRound))
        result = GameResult(
            didWin: saved > 0,
            score: saved,
            stars: stars,
            detail: saved == Self.wordsPerRound
                ? "أنقذت البالونات الخمسة كلها! \(points) 🎈"
                : "أنقذت \(saved.arabicCount) من \(Self.wordsPerRound.arabicCount) بالونات · \(points)",
            nextLevelPrompt: stars == 3 ? difficulty.harder.map { "جرّب مستوى \($0.title)" } : nil
        )
        stage = .finished
        GamesFeedback.play(saved > 0 ? .win : .lose)
    }
}

// MARK: - View

struct BalloonRescueGameView: View {
    @StateObject private var model = BalloonRescueModel()
    @EnvironmentObject private var progress: GamesProgress
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        GameShell(game: .balloon, subtitle: subtitle) {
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
            ? "كلمة \(model.wordNumber.arabicCount) من \(BalloonRescueModel.wordsPerRound.arabicCount)"
            : nil
    }

    private var intro: some View {
        GameIntroPanel(
            game: .balloon,
            difficulty: $model.difficulty,
            bestScore: progress.bestScore(for: .balloon),
            stars: progress.stars(for: .balloon),
            onStart: { model.start() }
        )
    }

    // MARK: - Board

    @ViewBuilder
    private var board: some View {
        if let word = model.word {
            ScrollView {
                VStack(spacing: AppSpacing.md) {
                    BalloonView(
                        fraction: model.livesFraction,
                        outcome: model.outcome
                    )
                    .frame(height: 150)

                    puffRow

                    GameHintBar(
                        emoji: word.category.emoji,
                        text: "\(word.category.title) · \(word.hint)",
                        fill: GamesPalette.balloonFill
                    )

                    wordRow(word)

                    switch model.outcome {
                    case .guessing:
                        keyboard
                        if !model.usedHint {
                            Button("اكشف أول حرف 💡") { model.revealFirstLetter() }
                                .buttonStyle(.appTertiary)
                        }
                    case .saved:
                        outcomePanel(
                            emoji: "🎈",
                            text: "أنقذته! \(word.vowelled)",
                            fill: AppColors.successSoft
                        )
                    case .landed:
                        outcomePanel(
                            emoji: "🪂",
                            text: "الكلمة كانت: \(word.vowelled)",
                            fill: AppColors.warningSoft
                        )
                    }
                }
                .padding(.horizontal, AppSpacing.screenMargin)
                .padding(.top, AppSpacing.xs)
                .padding(.bottom, AppSpacing.xl)
            }
        }
    }

    /// One puff of air per life left. Countable without reading.
    private var puffRow: some View {
        HStack(spacing: AppSpacing.sm) {
            ForEach(0..<model.maxLives, id: \.self) { index in
                Circle()
                    .fill(index < model.livesLeft ? GamesPalette.balloonAccent : GamesPalette.starEmpty)
                    .frame(width: 14, height: 14)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("الهواء المتبقي"))
        .accessibilityValue(Text("\(model.livesLeft.arabicCount) من \(model.maxLives.arabicCount)"))
    }

    private func wordRow(_ word: GamesWord) -> some View {
        HStack(spacing: AppSpacing.xs) {
            ForEach(Array(model.revealed.enumerated()), id: \.offset) { _, letter in
                GameLetterTile(
                    letter: letter,
                    fill: letter.isEmpty ? .empty : .exact,
                    side: tileSide(for: word.letterCount)
                )
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func tileSide(for count: Int) -> CGFloat {
        switch count {
        case ...4: return 54
        case 5:    return 48
        default:   return 42
        }
    }

    private var keyboard: some View {
        GameArabicKeyboard(
            state: { model.state(of: $0) },
            isDisabled: { model.guessed.contains($0) },
            onTap: { model.guess($0) }
        )
    }

    private func outcomePanel(emoji: String, text: String, fill: Color) -> some View {
        VStack(spacing: AppSpacing.md) {
            GameHintBar(emoji: emoji, text: text, fill: fill)
            Button(
                model.wordNumber >= BalloonRescueModel.wordsPerRound
                    ? "أنهِ الجولة" : "الكلمة التالية"
            ) {
                model.advance()
            }
            .buttonStyle(.appPrimary)
        }
    }

    // MARK: - Finished

    @ViewBuilder
    private var finished: some View {
        if let result = model.result {
            ZStack {
                GameOverPanel(
                    game: .balloon,
                    result: result,
                    onReplay: { model.start() },
                    onExit: { dismiss() }
                )
                if result.stars >= 2 { GameConfetti() }
            }
            .onAppear {
                progress.record(.balloon, score: result.score, stars: result.stars)
            }
        }
    }
}

/// The balloon, drawn from shapes rather than shipped as six PNGs.
///
/// Two reasons it is not the prototype's image sequence: a drawn balloon scales
/// to any screen without six more assets in the bundle, and it can move
/// *continuously* with the air left rather than snapping between six frames — a
/// child sees the balloon sag on the wrong letter, which is the feedback.
private struct BalloonView: View {
    /// 1 = full of air, 0 = empty.
    let fraction: Double
    let outcome: BalloonRescueModel.WordOutcome

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clamped: Double { min(max(fraction, 0), 1) }

    /// Never fully deflates while there is still a chance: at zero air the
    /// balloon has landed, and by then the outcome is showing anyway.
    private var scale: CGFloat { 0.55 + 0.45 * CGFloat(clamped) }

    /// Rises as it fills, sinks as it empties.
    private var lift: CGFloat {
        switch outcome {
        case .saved:    return -28
        case .landed:   return 34
        case .guessing: return 22 - 22 * CGFloat(clamped)
        }
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                ZStack {
                    Ellipse()
                        .fill(outcome == .landed ? GamesPalette.absent : GamesPalette.balloonAccent)
                        .frame(width: 86, height: 104)

                    Ellipse()
                        .fill(AppColors.onBrand.opacity(0.28))
                        .frame(width: 22, height: 34)
                        .offset(x: -18, y: -22)
                }

                // The neck.
                Triangle()
                    .fill(outcome == .landed ? GamesPalette.absent : GamesPalette.balloonAccent)
                    .frame(width: 20, height: 12)

                // The basket, on two ropes.
                ZStack(alignment: .top) {
                    HStack(spacing: 22) {
                        Capsule().fill(AppColors.inkFaint).frame(width: 2, height: 16)
                        Capsule().fill(AppColors.inkFaint).frame(width: 2, height: 16)
                    }
                    RoundedRectangle(cornerRadius: AppCornerRadius.sm, style: .continuous)
                        .fill(GamesPalette.scrambleAccent)
                        .frame(width: 34, height: 22)
                        .offset(y: 14)
                }
                .frame(height: 38)
            }
            .scaleEffect(scale)
            .offset(y: lift)
            .appAnimation(AppMotion.settle, value: clamped, reduceMotion: reduceMotion)
            .appAnimation(AppMotion.settle, value: outcome, reduceMotion: reduceMotion)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("البالون"))
        .accessibilityValue(Text(voiceOver))
    }

    private var voiceOver: String {
        switch outcome {
        case .saved:    return "طار عاليًا"
        case .landed:   return "هبط"
        case .guessing: return "\(Int(clamped * 100)) بالمئة من الهواء"
        }
    }
}

/// The balloon's neck. Small enough that a `Path` beats importing a shape asset.
private struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}
