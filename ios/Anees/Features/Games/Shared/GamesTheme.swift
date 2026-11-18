import SwiftUI

/// Palette for 🎮 مجموعة الألعاب.
///
/// The games section is additive, so it borrows the app's tokens (`AppColors`,
/// `AppSpacing`, `AppCornerRadius`) rather than redefining them, and adds only
/// what a game board needs and a learning card does not: the three
/// letter-feedback states a word puzzle uses, and one pastel pair per game so a
/// child who cannot yet read the labels still recognises a game by its colour.
///
/// Every hue here is picked to sit on the same cream ground as the rest of
/// Anees. Nothing in this file changes anything outside the games section.
enum GamesPalette {

    // MARK: - Hub

    /// The card that opens the section, and the hub's own hero band.
    static let hubFill = Color(hex: 0xE8E3F8)
    static let hubAccent = Color(hex: 0x6C5CE7)
    static let hubDeep = Color(hex: 0x4F3FC4)

    // MARK: - Letter feedback
    //
    // Used by كلمتي and مغامرة الحركات. A letter in the wrong place is amber,
    // never red — the same rule `AppColors.error` states for the rest of the
    // app: a child getting something wrong is not an error state.

    /// Right letter, right place.
    static let exact = Color(hex: 0x5FAE7C)
    /// Right letter, wrong place.
    static let present = Color(hex: 0xE8A33D)
    /// Not in the word at all.
    static let absent = Color(hex: 0xB9AEA8)
    /// An empty slot waiting for a letter.
    static let slot = Color(hex: 0xF3E9DF)

    // MARK: - Per-game colours

    /// كلمتي
    static let wordGuessFill = Color(hex: 0xDDEFE6)
    static let wordGuessAccent = Color(hex: 0x2E8F72)

    /// أنقذ البالون
    static let balloonFill = Color(hex: 0xFCE0E6)
    static let balloonAccent = Color(hex: 0xD4557A)

    /// رتّب الحروف
    static let scrambleFill = Color(hex: 0xFDEBD2)
    static let scrambleAccent = Color(hex: 0xD98A24)

    /// صيد الحروف
    static let huntFill = Color(hex: 0xDCEAF7)
    static let huntAccent = Color(hex: 0x3A7CB8)

    /// ذاكرة الكلمات
    static let memoryFill = Color(hex: 0xEDE2F8)
    static let memoryAccent = Color(hex: 0x8358BE)

    /// مغامرة الحركات
    static let harakatFill = Color(hex: 0xFBE0D8)
    static let harakatAccent = Color(hex: 0xC96140)

    // MARK: - Board furniture

    /// The face of a face-down memory card and of an untouched hunt tile.
    static let tileBack = Color(hex: 0xF6EDE4)
    /// A star a child has not earned yet.
    static let starEmpty = Color(hex: 0xE3D8CE)
}

/// Type sizes a game board needs and the app's reading scale does not have.
///
/// Declared here for the same reason `AppTypography` exists: a letter tile is
/// drawn on six screens, and without one place to name its size each screen
/// invents its own. Sizes are deliberately large — the glyph on a tile is the
/// whole point of the tile, and Arabic letters carry detail that disappears
/// below about twenty points.
enum GamesTypography {
    /// A letter inside a puzzle tile.
    static let tile = Font.system(size: 30, weight: .bold, design: .rounded)
    /// A letter on the on-screen keyboard.
    static let key = Font.system(size: 22, weight: .semibold, design: .rounded)
    /// The single big letter a round is about — the hunt's target, a haraka.
    static let target = Font.system(size: 64, weight: .bold, design: .rounded)
    /// The word under inspection in مغامرة الحركات.
    static let word = Font.system(size: 46, weight: .bold, design: .rounded)
    /// A running score or timer in the game header.
    static let hudValue = Font.system(size: 20, weight: .bold, design: .rounded)
    /// Emoji used as the subject of a card rather than as decoration.
    static let cardEmoji = Font.system(size: 40)
    /// The emoji on a game's tile in the hub.
    static let hubEmoji = Font.system(size: 34)
}

/// SF Symbols the games section uses and `AppIcons` does not have.
///
/// Declared here for the reason `AppIcons` gives: a symbol name is a string, so
/// a typo is a blank space at runtime rather than an error at compile time, and
/// one place to look is what keeps the vocabulary small.
///
/// Nothing directional lives here. `audit-ui.py` rejects any symbol whose name
/// contains `left` or `right`, which is why the haptics toggle is a waveform
/// rather than the more obvious `iphone.gen3.radiowaves.left.and.right` — the
/// rule is worth more than the nicer glyph.
enum GamesIcons {
    /// Haptics on.
    static let haptics = "waveform"
    /// Haptics off.
    static let hapticsOff = "waveform.slash"
    /// The moves counter in ذاكرة الكلمات.
    static let taps = "hand.tap.fill"
    /// Guesses remaining in كلمتي.
    static let lives = "heart.fill"
}
