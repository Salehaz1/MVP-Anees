import SwiftUI

/// Anees type scale.
///
/// Two constraints drive every value here:
///
/// 1. **Arabic script needs room.** Diacritics sit above the line and several
///    letters descend below it, so Arabic set at a Latin-appropriate size reads
///    as cramped and loses harakat legibility. Every size is a step larger than
///    a comparable Latin-first scale, and `AppTypography.lineSpacing` adds the
///    vertical air that `Font` alone does not.
/// 2. **The reader is 6–11 years old,** often still decoding letter shapes
///    rather than recognising whole words. Body copy starts at 18pt, not 15pt.
///
/// `Font.system(size:)` scales with Dynamic Type automatically in SwiftUI, so
/// these stay accessible without extra work.
enum AppTypography {

    // MARK: - Display & headings

    /// Splash wordmark, celebration screens.
    static let display = Font.system(size: 34, weight: .bold, design: .rounded)
    /// Screen titles.
    static let title = Font.system(size: 28, weight: .bold, design: .rounded)
    /// Section headers, card titles.
    static let headline = Font.system(size: 22, weight: .semibold, design: .rounded)

    // MARK: - Body

    /// Default reading size across the app.
    static let body = Font.system(size: 18, weight: .regular, design: .rounded)
    /// Body copy that needs weight without becoming a heading.
    static let bodyEmphasis = Font.system(size: 18, weight: .semibold, design: .rounded)
    /// Card subtitles and secondary descriptions.
    static let callout = Font.system(size: 16, weight: .regular, design: .rounded)
    /// Metadata, timestamps, helper text.
    static let caption = Font.system(size: 14, weight: .regular, design: .rounded)

    // MARK: - Components

    /// Button labels — semibold so they hold up against coral/teal fills.
    static let button = Font.system(size: 18, weight: .semibold, design: .rounded)
    /// Points, streak counts, scores.
    static let numeral = Font.system(size: 24, weight: .bold, design: .rounded)

    // MARK: - Reading module
    //
    // رفيق القراءة renders long-form Arabic that a child reads aloud. It gets its
    // own oversized pair so story text never inherits generic body sizing.

    /// Story body text in the reading companion.
    static let readingBody = Font.system(size: 24, weight: .regular, design: .rounded)
    /// A single letter or word shown for tracing, sounding out, or pronunciation.
    static let letterShowcase = Font.system(size: 72, weight: .bold, design: .rounded)

    // MARK: - Symbols and emoji
    //
    // Phase 2 defined a type scale for *text* and nothing for glyphs, so
    // sixteen call sites reached for `.font(.system(size:))` and invented their
    // own sizes. Icons need a scale for the same reason text does: without one
    // the same visual weight is spelled four different ways across six screens.
    //
    // Kept separate from the text scale because an icon is not read — it is
    // recognised — and the sizes that work for one do not follow from the other.

    /// Inline with caption text.
    static func icon(_ size: IconSize, weight: Font.Weight = .semibold) -> Font {
        .system(size: size.points, weight: weight)
    }

    /// Emoji used as illustration rather than as text.
    static func emoji(_ size: EmojiSize) -> Font {
        .system(size: size.points)
    }

    enum IconSize {
        /// 12 — chevrons between inline elements.
        case small
        /// 16 — inline with body text.
        case medium
        /// 20 — tab bar, list row accessories.
        case large
        /// 22 — the default for a control's own glyph.
        case control
        /// 28 — a screen's own icon.
        case feature

        var points: CGFloat {
            switch self {
            case .small:   return 12
            case .medium:  return 16
            case .large:   return 20
            case .control: return 22
            case .feature: return 28
            }
        }
    }

    enum EmojiSize {
        /// 28 — beside a line of text.
        case inline
        /// 30 — inside an achievement badge.
        case badge
        /// 52 — an empty-state illustration.
        case illustration
        /// 88 — an onboarding page.
        case hero
        /// 96 — the splash mascot.
        case splash

        var points: CGFloat {
            switch self {
            case .inline:       return 28
            case .badge:        return 30
            case .illustration: return 52
            case .hero:         return 88
            case .splash:       return 96
            }
        }
    }

    // MARK: - Line spacing
    //
    // Applied via `.lineSpacing(_:)`. These are *additional* leading on top of the
    // font's own, which is why they look large next to Latin-first values.

    /// Default extra leading for Arabic UI copy.
    static let lineSpacing: CGFloat = 6
    /// Extra leading for multi-line story text, where harakat collisions are worst.
    static let readingLineSpacing: CGFloat = 12
}
