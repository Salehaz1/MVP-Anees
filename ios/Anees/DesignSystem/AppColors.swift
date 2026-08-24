import SwiftUI

/// Anees brand palette.
///
/// Design decision: Anees commits to a single warm, light appearance. The cream
/// ground and coral mascot *are* the brand — a dark inversion would read as a
/// different product, and the audience (children, 6–11) uses the app in
/// supervised, well-lit settings. Dark-mode adaptation is deliberately out of
/// scope; revisit in Phase 18 only if user testing asks for it.
///
/// Never write a raw `Color(...)` in a view. Add it here first.
enum AppColors {

    // MARK: - Brand

    /// Primary action colour, taken from the owl mascot's body.
    static let coral = Color(hex: 0xFF7A59)
    /// Pressed/active state for coral surfaces.
    static let coralDeep = Color(hex: 0xE85D3D)
    /// Tinted background for coral-themed cards and badges.
    static let coralSoft = Color(hex: 0xFFE4DC)

    /// Secondary action colour, from the mascot's supporting accents.
    static let teal = Color(hex: 0x2EC4B6)
    /// Pressed/active state for teal surfaces.
    static let tealDeep = Color(hex: 0x1B9C90)
    /// Tinted background for teal-themed cards and badges.
    static let tealSoft = Color(hex: 0xD6F5F1)

    // MARK: - Surfaces

    /// App-wide page background.
    static let background = Color(hex: 0xFFF8F0)
    /// Alternate ground for grouped sections that need separation from `background`.
    static let backgroundAlt = Color(hex: 0xFDF0E3)
    /// Card and sheet fill.
    static let surface = Color.white
    /// Hairline dividers and card borders.
    static let border = Color(hex: 0xEFE2D6)

    // MARK: - Text

    /// Headings and body copy.
    static let ink = Color(hex: 0x3D3436)
    /// Supporting copy, subtitles, captions.
    static let inkSoft = Color(hex: 0x7A6C6F)
    /// Placeholders and disabled labels.
    static let inkFaint = Color(hex: 0xA89A9D)
    /// Text drawn on top of coral/teal fills.
    static let onBrand = Color.white

    // MARK: - Semantic

    /// Correct answers, completed goals.
    static let success = Color(hex: 0x6BBF59)
    static let successSoft = Color(hex: 0xE3F5DE)
    /// Streaks, points, "try again" prompts — encouraging, never alarming.
    static let warning = Color(hex: 0xFFB84D)
    static let warningSoft = Color(hex: 0xFFF0D6)
    /// Reserved for genuine failures (network, permissions) — not for wrong answers.
    /// Children see `warning` for mistakes, so errors stay non-punitive.
    static let error = Color(hex: 0xE05252)
    static let errorSoft = Color(hex: 0xFBE2E2)

    // MARK: - Module accents
    //
    // Each of the six learning modules owns one accent so a child can recognise
    // an activity by colour before they can reliably read its label.

    static let readingAccent = Color(hex: 0x5B8DEF)   // رفيق القراءة
    static let writingAccent = Color(hex: 0xFF7A59)   // مصحح الكتابة
    static let pronunciationAccent = Color(hex: 0x2EC4B6) // محسن النطق
    static let handwritingAccent = Color(hex: 0xA97BEA)   // مقيم الخط
    static let gameAccent = Color(hex: 0xFFB84D)      // لعبة الكلمات
    static let storyAccent = Color(hex: 0xEE6FA3)     // اصنع قصتك
}

extension Color {
    /// Builds a colour from a 24-bit RGB literal, e.g. `Color(hex: 0xFF7A59)`.
    /// Kept fileprivate-ish by convention: use `AppColors`, not this, in views.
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
