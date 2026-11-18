import SwiftUI

// MARK: - Model

/// One loose letter in the tray.
struct ScrambleTile: Identifiable, Equatable {
    let id: Int
    let letter: Character
    var isPlaced = false
}

/// 🧩 رتّب الحروف — rebuild a word from its scattered letters.
///
/// The quiet lesson is direction. Arabic is written right to left, and a child
/// who has been taught letters in isolation often assembles them left to right
/// without noticing. Here the first letter lands in the rightmost slot because
/// the whole app is laid out `.solvedToLeft` — the `HStack` puts index 0 on the
/// right on its own — so the correct habit is the one the game rewards, without
/// a single mirrored code path.
@MainActor
final class LetterScrambleModel: ObservableObject {

    enum Stage: Equatable {
        case intro
        case playing
        case finished
    }

    /// How the current word is going.
    enum Verdict: Equatable {
        case building
        case solved
        case wrong
    }

    @Published private(set) var stage: Stage = .intro
    @Published var difficulty: GameDifficulty = .easy

    @Published private(set) var word: GamesWord?
    @Published private(set) var slots: [Character?] = []
    @Published private(set) var tray: [ScrambleTile] = []
    @Published private(set) var verdict: Verdict = .building

    @Published private(set) var score = 0
    @Published private(set) var solved = 0
    /// Which word is on screen, 1-based. Distinct from `solved`, which counts
    /// the ones that went right — using that for the header made it read
    /// "كلمة 2 من 6" while word one was still showing its result.
    @Published private(set) var wordNumber = 0
    @Published private(set) var hintsUsed = 0
    @Published private(set) var result: GameResult?

    /// Words in a round. Six is about ninety seconds of play — long enough to
    /// feel like a session, short enough that a child finishes one.
    static let wordsPerRound = 6

    private var queue: [GamesWord] = []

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
        solved = 0
        wordNumber = 0
        hintsUsed = 0
        result = nil
        queue = Array(
            GamesWordBank.words(lengthIn: lengthRange).shuffled().prefix(Self.wordsPerRound)
        )
        stage = .playing
        next()
    }

    func exitToIntro() { stage = .intro }

    private func next() {
        verdict = .building
        guard let upcoming = queue.popLast() else {
            finish()
            return
        }
        word = upcoming
        wordNumber += 1
        let letters = upcoming.letters
        slots = Array(repeating: nil, count: letters.count)
        tray = Self.shuffledTray(from: letters)
    }

    /// Shuffles until the tray is not already the answer.
    ///
    /// A one-in-six chance of handing a child a solved puzzle is a bug they
    /// would find long before we did.
    static func shuffledTray(from letters: [Character]) -> [ScrambleTile] {
        guard letters.count > 1 else {
            return [ScrambleTile(id: 0, letter: letters[0])]
        }
        var order = Array(letters.indices)
        var attempts = 0
        repeat {
            order.shuffle()
            attempts += 1
        } while attempts < 12 && order.map({ letters[$0] }) == letters

        return order.enumerated().map { position, source in
            ScrambleTile(id: position, letter: letters[source])
        }
    }

    // MARK: - Play

    /// The next empty slot, counting from the start of the word.
    private var nextSlot: Int? {
        slots.firstIndex(where: { $0 == nil })
    }

    func place(_ tile: ScrambleTile) {
        guard stage == .playing, verdict == .building,
              let trayIndex = tray.firstIndex(where: { $0.id == tile.id }),
              !tray[trayIndex].isPlaced,
              let slot = nextSlot
        else { return }

        tray[trayIndex].isPlaced = true
        slots[slot] = tile.letter
        GamesFeedback.play(.tap)

        if nextSlot == nil { judge() }
    }

    /// Takes the last placed letter back. Only the last: letting a child pull a
    /// letter out of the middle turns a two-tap game into a puzzle about
    /// managing slots.
    func undo() {
        guard verdict != .solved,
              let lastFilled = slots.lastIndex(where: { $0 != nil })
        else { return }

        let letter = slots[lastFilled]
        slots[lastFilled] = nil
        verdict = .building

        if let trayIndex = tray.lastIndex(where: { $0.isPlaced && $0.letter == letter }) {
            tray[trayIndex].isPlaced = false
        }
        GamesFeedback.play(.tap)
    }

    /// Places the next correct letter, and says so. Costs points rather than
    /// being hidden or limited — a child who needs help should take it.
    func hint() {
        guard stage == .playing, verdict != .solved, let word, let slot = nextSlot else { return }

        let letters = word.letters
        guard slot < letters.count else { return }
        let needed = letters[slot]

        guard let trayIndex = tray.firstIndex(where: { !$0.isPlaced && $0.letter == needed })
        else { return }

        hintsUsed += 1
        score = max(0, score - 5)
        tray[trayIndex].isPlaced = true
        slots[slot] = needed
        GamesFeedback.play(.correct)

        if nextSlot == nil { judge() }
    }

    private func judge() {
        guard let word else { return }
        let attempt = slots.compactMap { $0 }

        if attempt == word.letters {
            verdict = .solved
            solved += 1
            // A word solved with no hints is worth double. The hint is free to
            // take and expensive to lean on, which is the balance that keeps it
            // useful.
            let base = 20 + word.letterCount * 5
            score += base * difficulty.scoreMultiplier
            GamesFeedback.play(.win)
        } else {
            verdict = .wrong
            GamesFeedback.play(.wrong)
        }
    }

    /// After a wrong attempt: everything goes back to the tray and the word
    /// stays. Nothing is lost except the attempt.
    func retryWord() {
        guard let word else { return }
        slots = Array(repeating: nil, count: word.letterCount)
        for index in tray.indices { tray[index].isPlaced = false }
        verdict = .building
    }

    func advance() { next() }

    private func finish() {
        word = nil
        let par = Double(Self.wordsPerRound)
        let stars = gamesStars(forFraction: Double(solved) / par)
        result = GameResult(
            didWin: solved > 0,
            score: score,
            stars: stars,
            detail: solved == Self.wordsPerRound
                ? "رتّبت كل الكلمات الست! والأهم أنك بدأت من اليمين في كل مرة 👌"
                : "رتّبت \(solved.arabicCount) من \(Self.wordsPerRound.arabicCount) كلمات",
            nextLevelPrompt: stars == 3 ? difficulty.harder.map { "جرّب مستوى \($0.title) — كلمات أطول!" } : nil
        )
        stage = .finished
        GamesFeedback.play(solved > 0 ? .win : .lose)
    }
}

// MARK: - View

struct LetterScrambleGameView: View {
    @StateObject private var model = LetterScrambleModel()
    @EnvironmentObject private var progress: GamesProgress
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GameShell(game: .scramble, subtitle: subtitle) {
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
        guard model.stage == .playing else { return nil }
        return "كلمة \(model.wordNumber.arabicCount) من \(LetterScrambleModel.wordsPerRound.arabicCount)"
    }

    private var intro: some View {
        GameIntroPanel(
            game: .scramble,
            difficulty: $model.difficulty,
            bestScore: progress.bestScore(for: .scramble),
            stars: progress.stars(for: .scramble),
            onStart: { model.start() }
        )
    }

    // MARK: - Board

    @ViewBuilder
    private var board: some View {
        if let word = model.word {
            ScrollView {
                VStack(spacing: AppSpacing.lg) {
                    clue(word)
                    slotRow(word)
                    directionNote
                    trayRow
                    controls(word)
                }
                .padding(.horizontal, AppSpacing.screenMargin)
                .padding(.top, AppSpacing.sm)
                .padding(.bottom, AppSpacing.xl)
            }
        }
    }

    private func clue(_ word: GamesWord) -> some View {
        VStack(spacing: AppSpacing.sm) {
            Text(word.emoji).font(GamesTypography.cardEmoji)
            Text(word.hint)
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.ink)
                .multilineTextAlignment(.center)
                .arabicText()
        }
        .frame(maxWidth: .infinity)
        .padding(AppSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.lg, style: .continuous)
                .fill(GamesPalette.scrambleFill)
        )
        .accessibilityElement(children: .combine)
    }

    private func slotRow(_ word: GamesWord) -> some View {
        HStack(spacing: AppSpacing.sm) {
            ForEach(Array(model.slots.enumerated()), id: \.offset) { index, letter in
                GameLetterTile(
                    letter: letter.map(String.init) ?? "",
                    fill: fill(at: index),
                    side: tileSide(for: word.letterCount)
                )
            }
        }
        .frame(maxWidth: .infinity)
        .appAnimation(AppMotion.settle, value: model.slots.compactMap { $0 }.count, reduceMotion: reduceMotion)
    }

    private func fill(at index: Int) -> GameLetterTile.Fill {
        guard model.slots.indices.contains(index), model.slots[index] != nil else { return .empty }
        switch model.verdict {
        case .building: return .pending
        case .solved:    return .exact
        case .wrong:    return .present
        }
    }

    /// Sized down for longer words so six tiles still fit an iPhone SE without
    /// the row scrolling sideways.
    private func tileSide(for count: Int) -> CGFloat {
        switch count {
        case ...3: return 60
        case 4:    return 56
        case 5:    return 50
        default:   return 44
        }
    }

    private var directionNote: some View {
        Text("ابدأ من اليمين ← اليسار")
            .font(AppTypography.caption)
            .foregroundStyle(AppColors.inkFaint)
    }

    private var trayRow: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: AppSpacing.sm), count: 4),
            spacing: AppSpacing.sm
        ) {
            ForEach(model.tray) { tile in
                Button { model.place(tile) } label: {
                    Text(String(tile.letter))
                        .font(GamesTypography.tile)
                        .foregroundStyle(AppColors.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: AppSpacing.minTouchTarget)
                        .background(
                            RoundedRectangle(cornerRadius: AppCornerRadius.md, style: .continuous)
                                .fill(AppColors.surface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: AppCornerRadius.md, style: .continuous)
                                .strokeBorder(AppColors.border, lineWidth: 1.5)
                        )
                        .opacity(tile.isPlaced ? 0.25 : 1)
                }
                .buttonStyle(.plain)
                .disabled(tile.isPlaced || model.verdict == .solved)
                .accessibilityLabel(Text(String(tile.letter)))
                .accessibilityHint(Text("ضع الحرف في الفراغ التالي"))
            }
        }
    }

    @ViewBuilder
    private func controls(_ word: GamesWord) -> some View {
        switch model.verdict {
        case .building:
            HStack(spacing: AppSpacing.sm) {
                Button("تراجع") { model.undo() }
                    .buttonStyle(.appTertiary)
                Button("تلميح 💡") { model.hint() }
                    .buttonStyle(.appSecondary)
            }

        case .wrong:
            VStack(spacing: AppSpacing.md) {
                GameHintBar(
                    emoji: "🤔",
                    text: "الترتيب غير صحيح — انظر إلى الصورة وحاول مرة أخرى",
                    fill: AppColors.warningSoft
                )
                Button("رتّبها من جديد") { model.retryWord() }
                    .buttonStyle(.appPrimary)
            }

        case .solved:
            VStack(spacing: AppSpacing.md) {
                GameHintBar(
                    emoji: "✅",
                    text: "\(word.vowelled) — \(word.hint)",
                    fill: AppColors.successSoft
                )
                Button(model.wordNumber >= LetterScrambleModel.wordsPerRound ? "أنهِ الجولة" : "الكلمة التالية") {
                    model.advance()
                }
                .buttonStyle(.appPrimary)
            }
        }
    }

    // MARK: - Finished

    @ViewBuilder
    private var finished: some View {
        if let result = model.result {
            ZStack {
                GameOverPanel(
                    game: .scramble,
                    result: result,
                    onReplay: { model.start() },
                    onExit: { dismiss() }
                )
                if result.stars >= 2 { GameConfetti() }
            }
            .onAppear {
                progress.record(.scramble, score: result.score, stars: result.stars)
            }
        }
    }
}
