import SwiftUI

// MARK: - Puzzle

/// One question: a word with a single haraka lifted off one of its letters.
struct HarakatPuzzle: Equatable {
    let word: GamesWord
    /// The letter the question is about, as it appears in the word.
    let letter: Character
    /// Offset of that letter inside `display`, counting characters.
    let letterOffset: Int
    /// The haraka that belongs there.
    let answer: Character
    /// The word with that one mark removed — the board's question.
    let display: String

    /// The four (or three) buttons, correct answer included, in a stable order.
    let options: [Character]
}

/// ✨ مغامرة الحركات — choose the vowel that makes the word.
///
/// The one skill in this section with no Latin equivalent, and the one Arabic
/// literacy actually turns on. Unvowelled Arabic is ambiguous by design: كتب is
/// كَتَبَ or كُتُب depending on marks a beginner cannot yet supply. A child who
/// can place a fatḥa can read; one who cannot is guessing at every word.
///
/// The question is generated from the bank's vowelled spellings rather than
/// stored as a separate list, so a word added for another game becomes a
/// question here for free — and the two can never disagree about how a word is
/// spelled.
@MainActor
final class HarakatModel: ObservableObject {

    enum Stage: Equatable {
        case intro
        case playing
        case finished
    }

    @Published private(set) var stage: Stage = .intro
    @Published var difficulty: GameDifficulty = .easy

    @Published private(set) var puzzle: HarakatPuzzle?
    @Published private(set) var chosen: Character?
    @Published private(set) var index = 0
    @Published private(set) var correct = 0
    @Published private(set) var streak = 0
    @Published private(set) var score = 0
    @Published private(set) var result: GameResult?

    static let questionsPerRound = 8

    private var queue: [HarakatPuzzle] = []

    private var lengthRange: ClosedRange<Int> {
        switch difficulty {
        case .easy:   return 3...4
        case .medium: return 3...5
        case .hard:   return 4...6
        }
    }

    /// Sukūn joins at متوسط. Asking a six-year-old to tell a sukūn from a fatḥa
    /// in their first round is asking them to guess.
    private var choiceCount: Int {
        difficulty == .easy ? 3 : 4
    }

    // MARK: - Lifecycle

    func start() {
        index = 0
        correct = 0
        streak = 0
        score = 0
        chosen = nil
        result = nil

        queue = GamesWordBank.words(lengthIn: lengthRange)
            .shuffled()
            .compactMap { Self.puzzle(from: $0, choices: choiceCount) }
            .prefix(Self.questionsPerRound)
            .reversed()

        // Every level has enough vowelled words to fill a round; this only
        // guards the case where a future edit to the bank breaks that.
        stage = queue.isEmpty ? .intro : .playing
        advance()
    }

    func exitToIntro() { stage = .intro }

    // MARK: - Question generation

    /// Builds a question from a word's vowelled spelling.
    ///
    /// Walks the vowelled string, collecting the letters that carry exactly one
    /// of the four basic marks, and picks one at random. Letters carrying a
    /// shadda are skipped: تُفّاح would otherwise ask about a ف whose mark is a
    /// doubling sign, which is a different lesson and a harder one.
    static func puzzle(from word: GamesWord, choices: Int) -> HarakatPuzzle? {
        // Scalars, not characters. `Array("قَمَر")` is ["قَ", "مَ", "ر"] — the
        // marks live *inside* the characters, so a character-level walk finds no
        // marks at all and every word yields nil. That produced a round with
        // nothing in it, which the game dutifully reported as a finished round
        // of zero.
        let scalars = Array(word.vowelled.unicodeScalars)
        var candidates: [(letterIndex: Int, markIndex: Int, mark: Unicode.Scalar)] = []

        for index in scalars.indices {
            let scalar = scalars[index]
            guard !GamesArabic.diacriticScalars.contains(scalar),
                  !scalar.properties.isWhitespace
            else { continue }

            guard index + 1 < scalars.count else { continue }
            let mark = scalars[index + 1]
            guard GamesArabic.harakatScalars.contains(mark) else { continue }

            // A mark that is itself followed by another mark — a shadda plus a
            // haraka — is not a clean single-haraka question.
            if index + 2 < scalars.count,
               GamesArabic.diacriticScalars.contains(scalars[index + 2]) { continue }

            candidates.append((index, index + 1, mark))
        }

        guard let pick = candidates.randomElement() else { return nil }

        var display = scalars
        display.remove(at: pick.markIndex)

        // The view tints one *character* of the rendered word, and a character
        // is a letter with whatever mark it carries. So the offset it needs is
        // how many letters precede the target — not the target's scalar index,
        // which counts the marks too.
        let letterOffset = scalars[..<pick.letterIndex]
            .filter { !GamesArabic.diacriticScalars.contains($0) }
            .count

        var options: Set<Character> = [Character(pick.mark)]
        let pool = choices >= 4
            ? GamesArabic.harakat
            : Array(GamesArabic.harakat.prefix(3))
        while options.count < min(choices, pool.count) {
            if let extra = pool.randomElement() { options.insert(extra) }
        }

        var displayScalars = String.UnicodeScalarView()
        for scalar in display { displayScalars.append(scalar) }

        return HarakatPuzzle(
            word: word,
            letter: Character(scalars[pick.letterIndex]),
            letterOffset: letterOffset,
            answer: Character(pick.mark),
            display: String(displayScalars),
            // Ordered by the teaching sequence, not shuffled: فتحة، ضمة، كسرة،
            // سكون in the same place every time means a child learns where each
            // button is and answers with the mark rather than with the position.
            options: GamesArabic.harakat.filter { options.contains($0) }
        )
    }

    // MARK: - Play

    private func advance() {
        chosen = nil
        guard let next = queue.popLast() else {
            finish()
            return
        }
        puzzle = next
        index += 1
    }

    var isAnswered: Bool { chosen != nil }

    var isCorrect: Bool {
        guard let chosen, let puzzle else { return false }
        return chosen == puzzle.answer
    }

    func choose(_ mark: Character) {
        guard stage == .playing, chosen == nil, let puzzle else { return }
        chosen = mark

        if mark == puzzle.answer {
            correct += 1
            streak += 1
            score += (12 + min(streak, 5) * 3) * difficulty.scoreMultiplier
            GamesFeedback.play(.correct)
        } else {
            streak = 0
            GamesFeedback.play(.wrong)
        }
    }

    func next() { advance() }

    var isLastQuestion: Bool { queue.isEmpty }

    private func finish() {
        puzzle = nil
        let stars = gamesStars(forFraction: Double(correct) / Double(Self.questionsPerRound))
        result = GameResult(
            didWin: correct > 0,
            score: score,
            stars: stars,
            detail: "أصبت \(correct.arabicCount) من \(Self.questionsPerRound.arabicCount). الحركات هي التي تجعل الكلمة تُقرأ صحيحة!",
            nextLevelPrompt: stars == 3 ? difficulty.harder.map { "جرّب مستوى \($0.title)" } : nil
        )
        stage = .finished
        GamesFeedback.play(correct > 0 ? .win : .lose)
    }

    /// What the mark does to the letter's sound. The reason a child gets one
    /// wrong is almost always that nobody said this out loud.
    static func explanation(for mark: Character, letter: Character) -> String {
        let base = String(letter)
        switch mark {
        case "\u{064E}":
            return "الفَتحة تُنطق مثل ألف قصيرة: \("\(base)\u{064E}".bidiIsolated)"
        case "\u{064F}":
            return "الضَّمة تُنطق مثل واو قصيرة: \("\(base)\u{064F}".bidiIsolated)"
        case "\u{0650}":
            return "الكَسرة تُنطق مثل ياء قصيرة: \("\(base)\u{0650}".bidiIsolated)"
        case "\u{0652}":
            return "السُّكون يعني أن الحرف ساكن بلا حركة: \("\(base)\u{0652}".bidiIsolated)"
        default:
            return GamesArabic.harakaName(mark)
        }
    }
}

// MARK: - View

struct HarakatGameView: View {
    @StateObject private var model = HarakatModel()
    @StateObject private var speaker = LetterSpeaker()
    @EnvironmentObject private var progress: GamesProgress
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        GameShell(game: .harakat, subtitle: subtitle) {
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
            ? "سؤال \(model.index.arabicCount) من \(HarakatModel.questionsPerRound.arabicCount)"
            : nil
    }

    private var intro: some View {
        GameIntroPanel(
            game: .harakat,
            difficulty: $model.difficulty,
            bestScore: progress.bestScore(for: .harakat),
            stars: progress.stars(for: .harakat),
            onStart: { model.start() }
        )
    }

    // MARK: - Board

    @ViewBuilder
    private var board: some View {
        if let puzzle = model.puzzle {
            ScrollView {
                VStack(spacing: AppSpacing.lg) {
                    wordCard(puzzle)
                    prompt(puzzle)
                    choices(puzzle)

                    if model.isAnswered {
                        verdict(puzzle)
                    }
                }
                .padding(.horizontal, AppSpacing.screenMargin)
                .padding(.top, AppSpacing.sm)
                .padding(.bottom, AppSpacing.xl)
            }
        }
    }

    /// The word, with the letter in question tinted.
    ///
    /// Rendered as one `AttributedString` rather than three `Text`s so the
    /// letters still join. Splitting an Arabic word into separate views breaks
    /// its shaping and produces four disconnected glyphs — a word no child
    /// would recognise.
    private func wordCard(_ puzzle: HarakatPuzzle) -> some View {
        VStack(spacing: AppSpacing.sm) {
            Text(model.isAnswered && model.isCorrect
                 ? tinted(puzzle.word.vowelled, offset: puzzle.letterOffset)
                 : tinted(puzzle.display, offset: puzzle.letterOffset))
                .font(GamesTypography.word)
                .lineSpacing(AppTypography.readingLineSpacing)

            HStack(spacing: AppSpacing.sm) {
                Text(puzzle.word.emoji).font(AppTypography.emoji(.inline))

                Button {
                    speaker.speak(puzzle.word.vowelled)
                } label: {
                    Image(systemName: AppIcons.listen)
                }
                .buttonStyle(.appIcon(tint: GamesPalette.harakatAccent))
                .accessibilityLabel(Text("استمع إلى الكلمة"))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(AppSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.lg, style: .continuous)
                .fill(GamesPalette.harakatFill)
        )
    }

    private func tinted(_ text: String, offset: Int) -> AttributedString {
        var attributed = AttributedString(text)
        attributed.foregroundColor = AppColors.ink

        let characters = attributed.characters
        guard offset >= 0, offset < characters.count else { return attributed }

        let start = characters.index(characters.startIndex, offsetBy: offset)
        let end = characters.index(start, offsetBy: 1)
        attributed[start..<end].foregroundColor = GamesPalette.harakatAccent
        return attributed
    }

    private func prompt(_ puzzle: HarakatPuzzle) -> some View {
        VStack(spacing: AppSpacing.xs) {
            Text("ما حركة الحرف \(String(puzzle.letter).bidiIsolated)؟")
                .font(AppTypography.bodyEmphasis)
                .foregroundStyle(AppColors.ink)
            Text(puzzle.word.hint)
                .font(AppTypography.caption)
                .foregroundStyle(AppColors.inkSoft)
                .multilineTextAlignment(.center)
                .arabicText()
        }
    }

    private func choices(_ puzzle: HarakatPuzzle) -> some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: AppSpacing.sm), count: 2),
            spacing: AppSpacing.sm
        ) {
            ForEach(puzzle.options, id: \.self) { mark in
                Button {
                    model.choose(mark)
                } label: {
                    VStack(spacing: AppSpacing.xs) {
                        Text(GamesArabic.harakaGlyph(mark))
                            .font(GamesTypography.tile)
                        Text(GamesArabic.harakaName(mark))
                            .font(AppTypography.caption)
                    }
                    .foregroundStyle(foreground(mark, puzzle: puzzle))
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: AppSpacing.minTouchTarget + AppSpacing.md)
                    .background(
                        RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                            .fill(background(mark, puzzle: puzzle))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                            .strokeBorder(
                                background(mark, puzzle: puzzle) == AppColors.surface
                                    ? AppColors.border : Color.clear,
                                lineWidth: 1.5
                            )
                    )
                }
                .buttonStyle(.plain)
                // `allowsHitTesting`, not `disabled`. Both stop the tap, but
                // `disabled` also dims the label — and here the fill *is* the
                // feedback, so dimming it washes out the one thing the child is
                // meant to read. VoiceOver still reaches it, which is right:
                // the colour is information, and it has an accessibilityValue.
                .allowsHitTesting(!model.isAnswered)
                .accessibilityLabel(Text(GamesArabic.harakaName(mark)))
            }
        }
    }

    private func background(_ mark: Character, puzzle: HarakatPuzzle) -> Color {
        guard model.isAnswered else { return AppColors.surface }
        if mark == puzzle.answer { return AppColors.success }
        if mark == model.chosen { return AppColors.warning }
        return AppColors.surface
    }

    private func foreground(_ mark: Character, puzzle: HarakatPuzzle) -> Color {
        background(mark, puzzle: puzzle) == AppColors.surface ? AppColors.ink : AppColors.onBrand
    }

    private func verdict(_ puzzle: HarakatPuzzle) -> some View {
        VStack(spacing: AppSpacing.md) {
            GameHintBar(
                emoji: model.isCorrect ? "🌟" : "💡",
                text: HarakatModel.explanation(for: puzzle.answer, letter: puzzle.letter),
                fill: model.isCorrect ? AppColors.successSoft : AppColors.warningSoft
            )

            Button(model.isLastQuestion ? "أنهِ الجولة" : "السؤال التالي") {
                model.next()
            }
            .buttonStyle(.appPrimary)
        }
        .onAppear {
            // Hearing the word correctly vowelled right after answering is what
            // connects the mark on the page to the sound in the mouth.
            speaker.speak(puzzle.word.vowelled)
        }
    }

    // MARK: - Finished

    @ViewBuilder
    private var finished: some View {
        if let result = model.result {
            ZStack {
                GameOverPanel(
                    game: .harakat,
                    result: result,
                    onReplay: { model.start() },
                    onExit: { dismiss() }
                )
                if result.stars >= 2 { GameConfetti() }
            }
            .onAppear {
                progress.record(.harakat, score: result.score, stars: result.stars)
            }
        }
    }
}
