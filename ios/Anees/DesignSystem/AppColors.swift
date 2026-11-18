import SwiftUI

/// Anees brand palette, sampled from the Anees logo and the approved UI mockups.
///
/// Design decision: Anees commits to a single warm, light appearance. The cream
/// ground and coral owl *are* the brand — a dark inversion would read as a
/// different product, and the audience (children, 6–11) uses the app in
/// supervised, well-lit settings. Dark-mode adaptation is deliberately out of
/// scope; revisit in Phase 18 only if user testing asks for it.
///
/// Never write a raw `Color(...)` in a view. Add it here first.
enum AppColors {

    // MARK: - Brand
    //
    // Coral is the owl's outline and every primary action. Teal is the owl's
    // wing and the tagline. Mint is the soft blob behind the mascot, and it
    // carries into card and section backgrounds.

    /// Primary action colour — buttons, active states, the wordmark.
    static let coral = Color(hex: 0xEE6C4D)
    /// Pressed state for coral surfaces.
    static let coralDeep = Color(hex: 0xD65A3C)
    /// Tinted background for coral badges and highlights.
    static let coralSoft = Color(hex: 0xFDE6DE)

    /// Secondary brand colour — the owl's wing, tagline text, teal accents.
    static let teal = Color(hex: 0x2A8C7C)
    /// Pressed state for teal surfaces.
    static let tealDeep = Color(hex: 0x1F6E61)
    /// Tinted background for teal-themed surfaces.
    static let tealSoft = Color(hex: 0xDDF0E7)

    /// The lighter of the two teals — the second wave under the home header,
    /// and the ripple the owl leaves when it takes off.
    static let turquoise = Color(hex: 0x57BFAE)

    /// The pale sage behind the mascot. Used for calm, non-actionable panels
    /// such as the daily-tip card.
    static let mint = Color(hex: 0xD5E9DF)

    // MARK: - Mascot
    //
    // The owl's own two colours. Its outline is `coral` and its wing is `teal`;
    // these are the parts of it that are neither. Used by `AneesOwl` only.

    /// The owl's body. A step lighter than the page so it reads as an object
    /// standing on the cream rather than a hole cut out of it.
    static let owlCream = Color(hex: 0xFFFBF5)
    /// Beak and feet.
    static let owlOrange = Color(hex: 0xF59A3C)

    /// The gold star in the logo — points, streaks, rewards.
    static let amber = Color(hex: 0xF5A623)
    static let amberSoft = Color(hex: 0xFDF2D5)

    // MARK: - Surfaces

    /// App-wide page background — the warm cream of the logo's ground.
    static let background = Color(hex: 0xFDF8F3)
    /// Alternate ground for grouped sections needing separation from `background`.
    static let backgroundAlt = Color(hex: 0xFBF1E8)
    /// Card and sheet fill.
    static let surface = Color.white
    /// Hairline dividers, card borders, text-field outlines.
    static let border = Color(hex: 0xF0E4DA)

    // MARK: - Text

    /// Headings and body copy — a warm near-black, never pure #000 on cream.
    static let ink = Color(hex: 0x3A3335)
    /// Subtitles, secondary descriptions, inactive tabs.
    static let inkSoft = Color(hex: 0x8A7F7B)
    /// Placeholders and disabled labels.
    static let inkFaint = Color(hex: 0xB5AAA6)
    /// Text drawn on top of coral/teal fills.
    static let onBrand = Color.white

    // MARK: - Semantic

    /// Correct answers, completed goals. A muted sage rather than a vivid green,
    /// to sit comfortably beside the mint brand tones.
    static let success = Color(hex: 0x6BAF7F)
    static let successSoft = Color(hex: 0xE2F0E6)

    /// Streaks, points, gentle "try again" prompts — encouraging, never alarming.
    static let warning = Color(hex: 0xF5A623)
    static let warningSoft = Color(hex: 0xFDF2D5)

    /// Reserved for genuine failures — network, permissions, invalid input.
    /// A child who gets an answer wrong sees `warning`, never this. Mistakes in
    /// Anees are never rendered in alarm red.
    static let error = Color(hex: 0xD9534F)
    static let errorSoft = Color(hex: 0xFAE3E2)
    /// Pressed state of a destructive button (حذف الحساب).
    static let errorDeep = Color(hex: 0xB8433F)

    // MARK: - Learning module palettes
    //
    // Each module owns a pastel card fill plus a saturated icon tint drawn from
    // the same hue. A child who cannot yet read the label still recognises an
    // activity by its colour. Fills stay pale so the cream page still reads as
    // the ground and the cards as objects resting on it.

    /// رفيق القراءة
    static let readingFill = Color(hex: 0xDDF0E7)
    static let readingAccent = Color(hex: 0x2A8C7C)

    /// مصحح الكتابة
    static let writingFill = Color(hex: 0xFDF2D5)
    static let writingAccent = Color(hex: 0xE09B2D)

    /// محسن النطق
    static let pronunciationFill = Color(hex: 0xDCEBF2)
    static let pronunciationAccent = Color(hex: 0x3E8CA8)

    /// مقيم الخط
    static let handwritingFill = Color(hex: 0xFCE7DA)
    static let handwritingAccent = Color(hex: 0xD97A4E)

    /// لعبة الكلمات
    static let gameFill = Color(hex: 0xFBE1E1)
    static let gameAccent = Color(hex: 0xD9645F)

    /// اصنع قصتك
    static let storyFill = Color(hex: 0xF0E4F8)
    static let storyAccent = Color(hex: 0x9B6FC4)

    /// صديقي الصوتي and any other not-yet-available module.
    static let lockedFill = Color(hex: 0xEFECE8)
    static let lockedAccent = Color(hex: 0xA69E98)
}

extension Color {
    /// Builds a colour from a 24-bit RGB literal, e.g. `Color(hex: 0xEE6C4D)`.
    /// Use `AppColors` in views, not this initialiser directly.
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: 1.0
        )
    }
}
