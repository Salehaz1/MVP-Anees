import SwiftUI

// MARK: - Difficulty

/// The three levels every game offers.
///
/// Shared so "سهل" means the same commitment in six games — a shorter word, a
/// smaller board, a slower clock — rather than each game inventing its own idea
/// of easy. A child who picks متوسط in one game knows what they are choosing in
/// the next.
enum GameDifficulty: String, CaseIterable, Identifiable {
    case easy
    case medium
    case hard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .easy:   return "سهل"
        case .medium: return "متوسط"
        case .hard:   return "صعب"
        }
    }

    var emoji: String {
        switch self {
        case .easy:   return "🙂"
        case .medium: return "😃"
        case .hard:   return "🤩"
        }
    }

    /// Multiplies a round's score, so choosing صعب is worth choosing.
    var scoreMultiplier: Int {
        switch self {
        case .easy:   return 1
        case .medium: return 2
        case .hard:   return 3
        }
    }

    /// The next level up, for the "جرّب مستوى أصعب" nudge after a perfect round.
    var harder: GameDifficulty? {
        switch self {
        case .easy:   return .medium
        case .medium: return .hard
        case .hard:   return nil
        }
    }
}

// MARK: - Shell

/// Chrome shared by every game screen: close, title, and a slot for the HUD.
///
/// The same relationship `ActivityScaffold` has with the six learning screens —
/// written once so a child who learns where the close button is in one game
/// finds it in all six. It does not scroll: a game board that scrolls under a
/// child's finger mid-tap is a game that feels broken, so each game lays itself
/// out inside the space it is given.
struct GameShell<HUD: View, Content: View>: View {
    let game: MiniGame
    var subtitle: String?
    let hud: HUD
    let content: Content

    @Environment(\.dismiss) private var dismiss

    init(
        game: MiniGame,
        subtitle: String? = nil,
        @ViewBuilder hud: () -> HUD,
        @ViewBuilder content: () -> Content
    ) {
        self.game = game
        self.subtitle = subtitle
        self.hud = hud()
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(AppColors.background)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: AppSpacing.sm) {
            Button { dismiss() } label: { Image(systemName: AppIcons.close) }
                .buttonStyle(.appIcon(tint: AppColors.inkSoft))
                .accessibilityLabel(Text("إغلاق اللعبة"))

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text("\(game.emoji) \(game.title)")
                    .font(AppTypography.bodyEmphasis)
                    .foregroundStyle(AppColors.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                if let subtitle {
                    Text(subtitle)
                        .font(AppTypography.caption)
                        .foregroundStyle(AppColors.inkSoft)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }

            Spacer(minLength: 0)

            hud
        }
        .padding(.horizontal, AppSpacing.screenMargin)
        .padding(.vertical, AppSpacing.sm)
    }
}

extension GameShell where HUD == EmptyView {
    init(
        game: MiniGame,
        subtitle: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.init(game: game, subtitle: subtitle, hud: { EmptyView() }, content: content)
    }
}

// MARK: - HUD

/// One reading in a game's header — score, lives, time left.
///
/// Icon *and* number, never a bare colour: the lives left in أنقذ البالون have
/// to be countable by a child who cannot yet read the label beside them.
struct GameHUDChip: View {
    let icon: String
    let value: String
    var tint: Color = AppColors.coral
    var label: String

    var body: some View {
        HStack(spacing: AppSpacing.xs) {
            Image(systemName: icon)
                .font(AppTypography.icon(.medium))
                .foregroundStyle(tint)
            Text(value.bidiIsolated)
                .font(GamesTypography.hudValue)
                .foregroundStyle(AppColors.ink)
                .monospacedDigit()
        }
        .padding(.horizontal, AppSpacing.sm)
        .frame(minHeight: 40)
        .background(Capsule().fill(AppColors.surface))
        .appShadow(.soft)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(value))
    }
}

// MARK: - Stars

/// The three-star rating a round earns.
///
/// Chosen over a percentage because a percentage is a mark and a star is a
/// reward, and this section is not a test — the graded activities are elsewhere
/// in the app and stay untouched.
struct GameStarRow: View {
    let earned: Int
    var size: CGFloat = 34
    var animates: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            ForEach(0..<3, id: \.self) { index in
                Image(systemName: AppIcons.star)
                    .font(.system(size: size, weight: .semibold))
                    .foregroundStyle(index < visible ? AppColors.amber : GamesPalette.starEmpty)
                    .scaleEffect(index < visible ? 1 : 0.82)
            }
        }
        .appAnimation(AppMotion.settle, value: visible, reduceMotion: reduceMotion)
        .onAppear {
            guard animates, !reduceMotion else { shown = earned; return }
            // One star at a time. Three stars appearing together is a result;
            // three stars arriving one after another is a small ceremony, and
            // that is the difference between a child closing the screen and a
            // child pressing "مرة أخرى".
            for step in 1...max(earned, 1) {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(step) * 0.28) {
                    shown = min(step, earned)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(earned.arabicCount) من 3 نجوم"))
    }

    private var visible: Int { animates ? shown : earned }
}

// MARK: - Intro

/// A game's start screen: what it is, what it teaches, how well you did before,
/// and the level picker.
///
/// Every game opens on one of these rather than dropping a child straight into a
/// board, because the rules of six different games cannot be guessed from the
/// first frame — and because a level chosen deliberately is a level a child
/// stays with.
struct GameIntroPanel: View {
    let game: MiniGame
    @Binding var difficulty: GameDifficulty
    let bestScore: Int
    let stars: Int
    let onStart: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: AppSpacing.lg) {
                Text(game.emoji)
                    .font(AppTypography.emoji(.hero))
                    .padding(.top, AppSpacing.md)

                VStack(spacing: AppSpacing.sm) {
                    Text(game.title)
                        .font(AppTypography.title)
                        .foregroundStyle(AppColors.ink)

                    AppBadge(
                        text: "يقوّي: \(game.skill)",
                        tint: game.accent,
                        fill: game.fill
                    )
                }

                Text(game.brief)
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.inkSoft)
                    .multilineTextAlignment(.center)
                    .arabicText()
                    .padding(.horizontal, AppSpacing.sm)

                if stars > 0 || bestScore > 0 {
                    VStack(spacing: AppSpacing.sm) {
                        GameStarRow(earned: stars, size: 26)
                        if bestScore > 0 {
                            Text("أفضل نتيجة: \(game.scoreLabel(bestScore))")
                                .font(AppTypography.caption)
                                .foregroundStyle(AppColors.inkSoft)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(AppSpacing.md)
                    .background(
                        RoundedRectangle(cornerRadius: AppCornerRadius.lg, style: .continuous)
                            .fill(AppColors.surface)
                    )
                }

                VStack(alignment: .leading, spacing: AppSpacing.sm) {
                    Text("اختر المستوى")
                        .font(AppTypography.bodyEmphasis)
                        .foregroundStyle(AppColors.ink)

                    GameDifficultyPicker(selection: $difficulty, accent: game.accent)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button("ابدأ اللعب", action: onStart)
                    .buttonStyle(.appPrimary)
                    .padding(.top, AppSpacing.xs)
            }
            .padding(.horizontal, AppSpacing.screenMargin)
            .padding(.bottom, AppSpacing.xl)
        }
    }
}

/// Three big pills. Large enough to hit, labelled in words and in emoji so the
/// level is readable before the words are.
struct GameDifficultyPicker: View {
    @Binding var selection: GameDifficulty
    var accent: Color = AppColors.coral

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            ForEach(GameDifficulty.allCases) { level in
                Button {
                    GamesFeedback.play(.tap)
                    selection = level
                } label: {
                    VStack(spacing: AppSpacing.xs) {
                        Text(level.emoji).font(AppTypography.emoji(.inline))
                        Text(level.title)
                            .font(AppTypography.caption)
                            .foregroundStyle(
                                selection == level ? AppColors.onBrand : AppColors.inkSoft
                            )
                    }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: AppSpacing.minTouchTarget + AppSpacing.md)
                    .background(
                        RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                            .fill(selection == level ? accent : AppColors.surface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                            .strokeBorder(
                                selection == level ? Color.clear : AppColors.border,
                                lineWidth: 1.5
                            )
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(level.title))
                .accessibilityAddTraits(
                    selection == level ? [.isButton, .isSelected] : .isButton
                )
            }
        }
    }
}

// MARK: - Result

/// How a round ended, and what to say about it.
struct GameResult: Equatable {
    let didWin: Bool
    let score: Int
    let stars: Int
    /// The line under the headline — the word that was hiding, how many were
    /// matched, whatever this game owes the child an explanation of.
    let detail: String
    /// Shown when the child cleared the level and there is a harder one.
    var nextLevelPrompt: String?
}

/// The end-of-round screen. Same shape for every game.
struct GameOverPanel: View {
    let game: MiniGame
    let result: GameResult
    let onReplay: () -> Void
    let onExit: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: AppSpacing.lg) {
                Text(result.didWin ? "🎉" : "💪")
                    .font(AppTypography.emoji(.hero))
                    .padding(.top, AppSpacing.lg)

                Text(headline)
                    .font(AppTypography.title)
                    .foregroundStyle(AppColors.ink)
                    .multilineTextAlignment(.center)

                GameStarRow(earned: result.stars, animates: true)

                Text(result.detail)
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.inkSoft)
                    .multilineTextAlignment(.center)
                    .arabicText()

                if result.score > 0 {
                    Text(game.scoreLabel(result.score))
                        .font(AppTypography.numeral)
                        .foregroundStyle(game.accent)
                        .padding(.horizontal, AppSpacing.lg)
                        .padding(.vertical, AppSpacing.sm)
                        .background(Capsule().fill(game.fill))
                }

                if let prompt = result.nextLevelPrompt {
                    Text(prompt)
                        .font(AppTypography.caption)
                        .foregroundStyle(AppColors.teal)
                        .multilineTextAlignment(.center)
                }

                VStack(spacing: AppSpacing.sm) {
                    Button("مرة أخرى", action: onReplay)
                        .buttonStyle(.appPrimary)
                    Button("رجوع إلى الألعاب", action: onExit)
                        .buttonStyle(.appTertiary)
                }
                .padding(.top, AppSpacing.xs)
            }
            .padding(.horizontal, AppSpacing.screenMargin)
            .padding(.bottom, AppSpacing.xl)
        }
    }

    /// Losing is never announced as losing.
    ///
    /// The palette note on `AppColors.error` says a child getting something
    /// wrong is not a failure state; the copy has to agree with it, or the
    /// colours are doing work the words undo.
    private var headline: String {
        if result.didWin {
            switch result.stars {
            case 3: return "ممتاز! نجومك الثلاث 🌟"
            case 2: return "أحسنت! جولة جميلة"
            default: return "أكملتها! 👏"
            }
        }
        return "قريب جدًّا — جرّب مرة أخرى"
    }
}

// MARK: - Letter tile

/// A single letter on a board, in one of the five states a puzzle can put it in.
struct GameLetterTile: View {
    enum Fill {
        /// Waiting to be filled.
        case empty
        /// Typed, not yet judged.
        case pending
        /// Right letter, right place.
        case exact
        /// Right letter, wrong place.
        case present
        /// Not in the word.
        case absent
    }

    let letter: String
    var fill: Fill = .empty
    var side: CGFloat = 52

    var body: some View {
        Text(letter)
            .font(GamesTypography.tile)
            .foregroundStyle(foreground)
            .frame(width: side, height: side)
            .background(
                RoundedRectangle(cornerRadius: AppCornerRadius.md, style: .continuous)
                    .fill(background)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppCornerRadius.md, style: .continuous)
                    .strokeBorder(border, lineWidth: 2)
            )
            .accessibilityLabel(Text(accessibility))
    }

    private var background: Color {
        switch fill {
        case .empty:   return GamesPalette.slot
        case .pending: return AppColors.surface
        case .exact:   return GamesPalette.exact
        case .present: return GamesPalette.present
        case .absent:  return GamesPalette.absent
        }
    }

    private var foreground: Color {
        switch fill {
        case .empty, .pending:          return AppColors.ink
        case .exact, .present, .absent: return AppColors.onBrand
        }
    }

    private var border: Color {
        switch fill {
        case .empty:   return AppColors.border
        case .pending: return AppColors.coral
        default:       return .clear
        }
    }

    /// VoiceOver hears the verdict, not just the letter. The colours are the
    /// whole feedback channel in this game, and a child using VoiceOver — or one
    /// who cannot separate green from amber — gets nothing from them.
    private var accessibility: String {
        let name = letter.isEmpty ? "فارغ" : letter
        switch fill {
        case .empty, .pending: return name
        case .exact:           return "\(name)، في مكانه الصحيح"
        case .present:         return "\(name)، موجود في الكلمة لكن في مكان آخر"
        case .absent:          return "\(name)، غير موجود في الكلمة"
        }
    }
}

// MARK: - Keyboard

/// The 28-letter Arabic keyboard كلمتي and أنقذ البالون type on.
///
/// Laid out in a `LazyVGrid` rather than as fixed rows, so the same keyboard
/// fits an iPhone SE and an iPad without a second layout — and so it reflows
/// rather than clipping at accessibility text sizes.
struct GameArabicKeyboard: View {
    /// How a key looks, which is the only memory a child has of what they have
    /// already tried.
    enum KeyState {
        case untouched
        case exact
        case present
        case absent
    }

    let state: (Character) -> KeyState
    let isDisabled: (Character) -> Bool
    let onTap: (Character) -> Void
    /// Drawn as a wider key at the end of the grid. Nil in games that never
    /// delete — أنقذ البالون commits every letter the moment it is pressed.
    var onDelete: (() -> Void)?
    var onSubmit: (() -> Void)?
    var submitTitle: String = "تحقّق"
    var canSubmit: Bool = false

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: AppSpacing.xs),
        count: 7
    )

    var body: some View {
        VStack(spacing: AppSpacing.sm) {
            LazyVGrid(columns: columns, spacing: AppSpacing.xs) {
                ForEach(GamesArabic.alphabet, id: \.self) { letter in
                    key(letter)
                }
            }

            if onDelete != nil || onSubmit != nil {
                HStack(spacing: AppSpacing.sm) {
                    if let onDelete {
                        Button {
                            GamesFeedback.play(.tap)
                            onDelete()
                        } label: {
                            Image(systemName: "delete.backward")
                                .font(AppTypography.icon(.control))
                                .foregroundStyle(AppColors.ink)
                                .frame(maxWidth: .infinity)
                                .frame(height: AppSpacing.minTouchTarget)
                                .background(
                                    RoundedRectangle(
                                        cornerRadius: AppCornerRadius.md, style: .continuous
                                    )
                                    .fill(AppColors.surface)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("امسح آخر حرف"))
                    }

                    if let onSubmit {
                        // The frame and fill go on the *label*, not on the
                        // Button. Applied outside, they resize the layout while
                        // leaving the hit area on the glyphs alone — a
                        // full-width coral bar that only responds if a child
                        // lands on the four letters in the middle of it.
                        Button {
                            onSubmit()
                        } label: {
                            Text(submitTitle)
                                .font(AppTypography.button)
                                .foregroundStyle(AppColors.onBrand)
                                .frame(maxWidth: .infinity)
                                .frame(height: AppSpacing.minTouchTarget)
                                .background(
                                    RoundedRectangle(
                                        cornerRadius: AppCornerRadius.md, style: .continuous
                                    )
                                    .fill(canSubmit ? AppColors.coral : AppColors.inkFaint)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!canSubmit)
                        .accessibilityLabel(Text(submitTitle))
                    }
                }
            }
        }
    }

    private func key(_ letter: Character) -> some View {
        let disabled = isDisabled(letter)
        return Button {
            GamesFeedback.play(.tap)
            onTap(letter)
        } label: {
            Text(String(letter))
                .font(GamesTypography.key)
                .foregroundStyle(foreground(state(letter)))
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(
                    RoundedRectangle(cornerRadius: AppCornerRadius.sm, style: .continuous)
                        .fill(background(state(letter)))
                )
                .opacity(disabled ? 0.55 : 1)
        }
        .buttonStyle(.plain)
        // Already-guessed keys carry their verdict in their fill and are dimmed
        // once, deliberately, by `.opacity` above. `disabled` would dim them a
        // second time and make green and grey hard to tell apart.
        .allowsHitTesting(!disabled)
        .accessibilityLabel(Text(String(letter)))
        .accessibilityValue(Text(voiceOver(state(letter))))
    }

    private func background(_ keyState: KeyState) -> Color {
        switch keyState {
        case .untouched: return AppColors.surface
        case .exact:     return GamesPalette.exact
        case .present:   return GamesPalette.present
        case .absent:    return GamesPalette.absent
        }
    }

    private func foreground(_ keyState: KeyState) -> Color {
        keyState == .untouched ? AppColors.ink : AppColors.onBrand
    }

    private func voiceOver(_ keyState: KeyState) -> String {
        switch keyState {
        case .untouched: return ""
        case .exact:     return "في مكانه الصحيح"
        case .present:   return "موجود في الكلمة"
        case .absent:    return "غير موجود"
        }
    }
}

// MARK: - Timer bar

/// A countdown a child can read without reading.
///
/// Drains from the leading edge — the right in Arabic — and turns amber in the
/// last quarter, so "hurry" arrives as a colour before it arrives as a number.
struct GameTimerBar: View {
    /// 0…1 of the time still left.
    let remaining: Double

    private var clamped: Double { min(max(remaining, 0), 1) }

    private var tint: Color {
        clamped <= 0.25 ? AppColors.warning : AppColors.teal
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(AppColors.backgroundAlt)
                Capsule()
                    .fill(tint)
                    .frame(width: geometry.size.width * clamped)
            }
        }
        .frame(height: 10)
        .accessibilityElement()
        .accessibilityLabel(Text("الوقت المتبقي"))
        .accessibilityValue(Text("\(Int(clamped * 100)) بالمئة"))
    }
}

// MARK: - Celebration

/// A short shower of confetti over a won round.
///
/// One pass, not a loop: a celebration that never stops stops being a
/// celebration, and a permanently animating layer is exactly what Reduce Motion
/// exists to switch off — which this honours by drawing nothing at all.
struct GameConfetti: View {
    var pieces: Int = 22

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var launched = false

    private let symbols = ["🎉", "⭐", "✨", "🎊", "🌟"]

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                ForEach(0..<pieces, id: \.self) { index in
                    Text(symbols[index % symbols.count])
                        .font(AppTypography.emoji(.inline))
                        .position(
                            x: position(index, width: geometry.size.width),
                            y: launched ? geometry.size.height + 40 : -40
                        )
                        .opacity(launched ? 0 : 1)
                        .animation(
                            .easeIn(duration: 1.6 + Double(index % 5) * 0.2)
                                .delay(Double(index % 7) * 0.08),
                            value: launched
                        )
                }
            }
            .onAppear { if !reduceMotion { launched = true } }
        }
        .allowsHitTesting(false)
        .opacity(reduceMotion ? 0 : 1)
        .accessibilityHidden(true)
    }

    /// Deterministic spread rather than `random`, so the pieces do not re-scatter
    /// on every redraw of the view they sit over.
    private func position(_ index: Int, width: CGFloat) -> CGFloat {
        let step = width / CGFloat(max(pieces, 1))
        let jitter = CGFloat((index * 37) % 40) - 20
        return min(max(step * CGFloat(index) + jitter, 8), max(width - 8, 8))
    }
}

// MARK: - Board hint

/// The tinted strip a game uses to say one short thing — a clue, a category, a
/// nudge. Kept to one component so six games do not each invent a banner.
struct GameHintBar: View {
    let emoji: String
    let text: String
    var fill: Color = AppColors.mint

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            Text(emoji).font(AppTypography.emoji(.inline))
            Text(text)
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.ink)
                .arabicText()
            Spacer(minLength: 0)
        }
        .padding(AppSpacing.md)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.lg, style: .continuous)
                .fill(fill)
        )
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Presentation

extension View {
    /// Presents a games screen edge to edge.
    ///
    /// `fullScreenCover` rather than `sheet`: a game board with a card flip and
    /// a letter grid should not also carry a swipe-down-to-dismiss gesture, and
    /// the section is a destination rather than a detail over the home screen.
    ///
    /// Wrapped for the same reason `pagedStyle()` in `OnboardingView` is:
    /// `fullScreenCover` does not exist on the macOS SDK that
    /// `scripts/typecheck-ios.sh` compiles against, and the fallback keeps the
    /// section verifiable there.
    func gamesCover<Content: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        #if os(iOS)
        return fullScreenCover(isPresented: isPresented, content: content)
        #else
        return sheet(isPresented: isPresented, content: content)
        #endif
    }

    /// The `Identifiable` form, for presenting whichever game was tapped.
    func gamesCover<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        #if os(iOS)
        return fullScreenCover(item: item, content: content)
        #else
        return sheet(item: item, content: content)
        #endif
    }
}
