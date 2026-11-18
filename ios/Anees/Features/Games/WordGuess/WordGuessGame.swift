import SwiftUI

// MARK: - Model

/// One submitted guess and the verdict on each of its letters.
struct WordGuessRow: Equatable {
    let letters: [Character]
    let marks: [GameLetterTile.Fill]
}

/// 🟩 كلمتي — deduce a hidden word from coloured clues.
///
/// The project's `Game Center/wordle.py` prototype, rebuilt as a game a child
/// can actually finish. Three changes carry most of that:
///
/// - **Three letters at easy.** A five-letter Arabic word is a hard puzzle for
///   an adult; the prototype's fixed length made the game unplayable for the
///   audience it was written for.
/// - **A clue from the first guess.** The picture and the category are on
///   screen from the start, so the round is deduction with a foothold rather
///   than a blind search.
/// - **Duplicate letters scored properly.** The prototype used `find`, which
///   marks the first occurrence and misreads every word with a repeated letter
///   — رمّان, فلفل, سكّر. This does the standard two-pass count.
@MainActor
final class WordGuessModel: ObservableObject {

    enum Stage: Equatable {
        case intro
        case playing
        case won
        case lost
    }

    static let attempts = 6

    @Published private(set) var stage: Stage = .intro
    @Published var difficulty: GameDifficulty = .easy

    @Published private(set) var answer: GamesWord?
    @Published private(set) var rows: [WordGuessRow] = []
    @Published private(set) var draft: [Character] = []
    @Published private(set) var result: GameResult?
    /// Set when a guess is rejected before it costs an attempt.
    @Published private(set) var notice: String?

    /// Best state seen for each letter across every guess so far. `exact` beats
    /// `present` beats `absent`, so a key never downgrades — a child who has
    /// learned ر is in the word should not see that fact disappear.
    @Published private(set) var keyStates: [Character: GameArabicKeyboard.KeyState] = [:]

    var length: Int {
        switch difficulty {
        case .easy:   return 3
        case .medium: return 4
        case .hard:   return 5
        }
    }

    var attemptsUsed: Int { rows.count }
    var attemptsLeft: Int { Self.attempts - rows.count }

    /// The category — "خضار", "حيوان" — narrows the field without answering.
    var showsCategory: Bool {
        switch difficulty {
        case .easy:   return true
        case .medium: return rows.count >= 1
        case .hard:   return rows.count >= 2
        }
    }

    /// The full clue, which for a three-letter word usually *is* the answer.
    ///
    /// Held back a couple of guesses even at easy. Handing a child "خضار
    /// برتقالي يحبّه الأرنب" on the empty board turns a deduction game into a
    /// spelling exercise — worth having, but it should be the rescue rather than
    /// the opening move.
    var showsHint: Bool {
        switch difficulty {
        case .easy:   return rows.count >= 2
        case .medium: return rows.count >= 3
        case .hard:   return rows.count >= 4
        }
    }

    // MARK: - Lifecycle

    func start() {
        rows = []
        draft = []
        keyStates = [:]
        notice = nil
        result = nil

        let pool = GamesWordBank.spellable(length: length)
        answer = pool.randomElement()
        // The bank always has words at every offered length. If it somehow does
        // not, say so instead of presenting an unwinnable board.
        stage = answer == nil ? .intro : .playing
    }

    func exitToIntro() { stage = .intro }

    // MARK: - Typing

    func type(_ letter: Character) {
        guard stage == .playing, draft.count < length else { return }
        notice = nil
        draft.append(letter)
    }

    func backspace() {
        guard stage == .playing, !draft.isEmpty else { return }
        notice = nil
        draft.removeLast()
    }

    var canSubmit: Bool { stage == .playing && draft.count == length }

    // MARK: - Guessing

    func submit() {
        guard canSubmit, let answer else { return }

        let target = answer.letters
        let marks = Self.mark(guess: draft, against: target)
        rows.append(WordGuessRow(letters: draft, marks: marks))

        for (index, letter) in draft.enumerated() {
            promote(letter, to: marks[index])
        }

        let solved = marks.allSatisfy { $0 == .exact }
        draft = []

        if solved {
            stage = .won
            GamesFeedback.play(.win)
            finish(didWin: true)
        } else if rows.count >= Self.attempts {
            stage = .lost
            GamesFeedback.play(.lose)
            finish(didWin: false)
        } else {
            GamesFeedback.play(marks.contains(.exact) ? .correct : .tap)
        }
    }

    /// Standard two-pass marking, which is the only way repeated letters come
    /// out right.
    ///
    /// Pass one claims the exact positions. Pass two spends what is left of each
    /// letter's count on the misplaced ones, so guessing فلفل against فلفل marks
    /// both ف and both ل, while guessing ففف marks one ف and greys the other
    /// two — instead of promising a child three ف that are not there.
    static func mark(guess: [Character], against answer: [Character]) -> [GameLetterTile.Fill] {
        var marks = [GameLetterTile.Fill](repeating: .absent, count: guess.count)
        var remaining: [Character: Int] = [:]

        for (index, letter) in answer.enumerated() where index < guess.count {
            if guess[index] == letter {
                marks[index] = .exact
            } else {
                remaining[letter, default: 0] += 1
            }
        }
        // Any answer letters past the guess's length still count as unmatched.
        if answer.count > guess.count {
            for letter in answer[guess.count...] {
                remaining[letter, default: 0] += 1
            }
        }

        for index in guess.indices where marks[index] != .exact {
            let letter = guess[index]
            if let left = remaining[letter], left > 0 {
                marks[index] = .present
                remaining[letter] = left - 1
            }
        }
        return marks
    }

    private func promote(_ letter: Character, to fill: GameLetterTile.Fill) {
        let candidate: GameArabicKeyboard.KeyState
        switch fill {
        case .exact:   candidate = .exact
        case .present: candidate = .present
        default:       candidate = .absent
        }

        let rank: (GameArabicKeyboard.KeyState) -> Int = { state in
            switch state {
            case .untouched: return 0
            case .absent:    return 1
            case .present:   return 2
            case .exact:     return 3
            }
        }

        let current = keyStates[letter] ?? .untouched
        if rank(candidate) > rank(current) { keyStates[letter] = candidate }
    }

    // MARK: - Finish

    private func finish(didWin: Bool) {
        guard let answer else { return }

        let stars = didWin ? Self.stars(forAttempts: rows.count) : 0
        let score = didWin
            ? (10 + (Self.attempts - rows.count) * 12) * difficulty.scoreMultiplier
            : 0

        result = GameResult(
            didWin: didWin,
            score: score,
            stars: stars,
            detail: didWin
                ? "\(answer.emoji) \(answer.vowelled) — \(answer.hint)\nحللتها في \(rows.count.arabicCounted(singular: "محاولة واحدة", dual: "محاولتين", plural: "محاولات", accusative: "محاولة"))"
                : "\(answer.emoji) الكلمة كانت \(answer.vowelled) — \(answer.hint)",
            nextLevelPrompt: stars == 3
                ? difficulty.harder.map { "جرّب مستوى \($0.title) — حرف إضافي" }
                : nil
        )
    }

    /// Explicit bands rather than a fraction, because "solved it on the last
    /// guess" deserves a star and any smooth curve over six attempts takes it
    /// away.
    static func stars(forAttempts used: Int) -> Int {
        switch used {
        case ...2: return 3
        case 3, 4: return 2
        default:   return 1
        }
    }
}

// MARK: - View

struct WordGuessGameView: View {
    @StateObject private var model = WordGuessModel()
    @EnvironmentObject private var progress: GamesProgress
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        GameShell(game: .wordGuess, subtitle: subtitle) {
            if model.stage == .playing {
                GameHUDChip(
                    icon: GamesIcons.lives,
                    value: model.attemptsLeft.arabicCount,
                    tint: GamesPalette.balloonAccent,
                    label: "المحاولات المتبقية"
                )
            }
        } content: {
            switch model.stage {
            case .intro:      intro
            case .playing:    board
            case .won, .lost: finished
            }
        }
    }

    private var subtitle: String? {
        model.stage == .playing
            ? "\(model.length.arabicCount) حروف · \(WordGuessModel.attempts.arabicCount) محاولات"
            : nil
    }

    private var intro: some View {
        GameIntroPanel(
            game: .wordGuess,
            difficulty: $model.difficulty,
            bestScore: progress.bestScore(for: .wordGuess),
            stars: progress.stars(for: .wordGuess),
            onStart: { model.start() }
        )
    }

    // MARK: - Board

    @ViewBuilder
    private var board: some View {
        if let answer = model.answer {
            ScrollView {
                VStack(spacing: AppSpacing.md) {
                    legend

                    if model.showsHint {
                        GameHintBar(
                            emoji: answer.emoji,
                            text: "\(answer.category.title) · \(answer.hint)",
                            fill: GamesPalette.wordGuessFill
                        )
                    } else if model.showsCategory {
                        GameHintBar(
                            emoji: answer.category.emoji,
                            text: answer.category.title,
                            fill: GamesPalette.wordGuessFill
                        )
                    }

                    grid

                    if let notice = model.notice {
                        Text(notice)
                            .font(AppTypography.caption)
                            .foregroundStyle(AppColors.warning)
                    }

                    GameArabicKeyboard(
                        state: { model.keyStates[$0] ?? .untouched },
                        isDisabled: { _ in false },
                        onTap: { model.type($0) },
                        onDelete: { model.backspace() },
                        onSubmit: { model.submit() },
                        submitTitle: "تحقّق",
                        canSubmit: model.canSubmit
                    )
                }
                .padding(.horizontal, AppSpacing.screenMargin)
                .padding(.top, AppSpacing.xs)
                .padding(.bottom, AppSpacing.xl)
            }
        }
    }

    /// What the colours mean, on screen rather than in a rulebook.
    ///
    /// Wordle's convention is not obvious and it is the whole interface. A child
    /// who has to infer it spends their six guesses learning the game instead of
    /// playing it.
    private var legend: some View {
        HStack(spacing: AppSpacing.md) {
            legendItem(color: GamesPalette.exact, text: "في مكانه")
            legendItem(color: GamesPalette.present, text: "مكان آخر")
            legendItem(color: GamesPalette.absent, text: "ليس فيها")
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func legendItem(color: Color, text: String) -> some View {
        HStack(spacing: AppSpacing.xs) {
            RoundedRectangle(cornerRadius: AppCornerRadius.sm, style: .continuous)
                .fill(color)
                .frame(width: 16, height: 16)
            Text(text)
                .font(AppTypography.caption)
                .foregroundStyle(AppColors.inkSoft)
        }
    }

    private var grid: some View {
        VStack(spacing: AppSpacing.xs) {
            ForEach(0..<WordGuessModel.attempts, id: \.self) { row in
                HStack(spacing: AppSpacing.xs) {
                    ForEach(0..<model.length, id: \.self) { column in
                        GameLetterTile(
                            letter: letter(row: row, column: column),
                            fill: fill(row: row, column: column),
                            side: tileSide
                        )
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Sized so six rows *and* the keyboard fit a 6.1" phone without scrolling.
    ///
    /// The board scrolls if it has to — an accessibility text size or a smaller
    /// device will still push it over — but a child should not have to scroll to
    /// find the key that submits their first guess.
    private var tileSide: CGFloat {
        switch model.length {
        case 3:  return 50
        case 4:  return 48
        default: return 44
        }
    }

    private func letter(row: Int, column: Int) -> String {
        if row < model.rows.count {
            return String(model.rows[row].letters[column])
        }
        if row == model.rows.count, column < model.draft.count {
            return String(model.draft[column])
        }
        return ""
    }

    private func fill(row: Int, column: Int) -> GameLetterTile.Fill {
        if row < model.rows.count { return model.rows[row].marks[column] }
        if row == model.rows.count, column < model.draft.count { return .pending }
        return .empty
    }

    // MARK: - Finished

    @ViewBuilder
    private var finished: some View {
        if let result = model.result {
            ZStack {
                GameOverPanel(
                    game: .wordGuess,
                    result: result,
                    onReplay: { model.start() },
                    onExit: { dismiss() }
                )
                if result.stars >= 2 { GameConfetti() }
            }
            .onAppear {
                progress.record(.wordGuess, score: result.score, stars: result.stars)
            }
        }
    }
}
