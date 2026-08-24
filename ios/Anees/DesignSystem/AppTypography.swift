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

    // MARK: - Line spacing
    //
    // Applied via `.lineSpacing(_:)`. These are *additional* leading on top of the
    // font's own, which is why they look large next to Latin-first values.

    /// Default extra leading for Arabic UI copy.
    static let lineSpacing: CGFloat = 6
    /// Extra leading for multi-line story text, where harakat collisions are worst.
    static let readingLineSpacing: CGFloat = 12
}
