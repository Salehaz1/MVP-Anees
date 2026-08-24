import SwiftUI

/// RTL environment setup.
///
/// Anees renders right-to-left unconditionally, not "when the device is Arabic".
/// The app has one language, so the layout direction is a property of the product
/// rather than of the device — a child whose iPad is set to English still gets the
/// Arabic app, laid out correctly.
///
/// Applying this at the root is what makes RTL *structural*. Every `HStack`,
/// `.leading`/`.trailing` alignment, `.padding(.leading)`, `ScrollView` resting
/// position, navigation push/pop direction, and swipe-back gesture resolves from
/// `layoutDirection`. Right-aligning text alone would leave all of that backwards.
struct RightToLeftRoot: ViewModifier {
    func body(content: Content) -> some View {
        content
            .environment(\.layoutDirection, .rightToLeft)
            .environment(\.locale, AppLocale.locale)
            .environment(\.calendar, AppLocale.calendar)
    }
}

extension View {
    /// Applies Anees' Arabic layout direction, locale, and calendar.
    /// Call once, at the root scene.
    func aneesRightToLeft() -> some View {
        modifier(RightToLeftRoot())
    }
}

// MARK: - Multi-line Arabic text

/// Applies the extra leading Arabic needs.
///
/// `Font` alone does not give stacked harakat enough vertical room, so multi-line
/// Arabic set without this collides. Single-line labels don't need it.
struct ArabicTextModifier: ViewModifier {
    var spacing: CGFloat = AppTypography.lineSpacing

    func body(content: Content) -> some View {
        content
            .lineSpacing(spacing)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    /// Multi-line Arabic body copy: correct leading, leading-aligned, allowed to grow.
    func arabicText(spacing: CGFloat = AppTypography.lineSpacing) -> some View {
        modifier(ArabicTextModifier(spacing: spacing))
    }

    /// Long-form story text in رفيق القراءة, which needs more room again.
    func arabicReadingText() -> some View {
        modifier(ArabicTextModifier(spacing: AppTypography.readingLineSpacing))
    }
}

// MARK: - Bidirectional isolation

extension String {
    /// Wraps the string in Unicode isolate marks.
    ///
    /// Needed whenever Arabic sits beside neutral or Latin characters — a score
    /// like "3 / 10", a percentage, an email address, a letter shown next to an
    /// underscore placeholder. Without isolation the bidi algorithm reorders the
    /// run and "3 / 10" renders as "10 / 3".
    ///
    /// The existing Hangman prototype in `Game Center/` hit exactly this and
    /// solved it the same way; the fix belongs in the app layer too.
    var bidiIsolated: String {
        "\u{2068}\(self)\u{2069}" // FSI … PDI
    }

    /// Forces a left-to-right run inside RTL context — emails, URLs, phone numbers.
    var forcedLTR: String {
        "\u{2066}\(self)\u{2069}" // LRI … PDI
    }
}

// MARK: - Development helper

#if DEBUG
/// Renders a view in both layout directions side by side.
///
/// Mirroring bugs are invisible when you only ever look at the RTL build — a
/// stack that happens to look right in Arabic may be structurally hardcoded.
/// Seeing both at once makes an unmirrored layout obvious.
struct LayoutDirectionPreview<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 0) {
            labelled("RTL — العربية") {
                content.environment(\.layoutDirection, .rightToLeft)
            }
            Divider()
            labelled("LTR — reference") {
                content.environment(\.layoutDirection, .leftToRight)
            }
        }
    }

    @ViewBuilder
    private func labelled<Inner: View>(
        _ title: String,
        @ViewBuilder inner: () -> Inner
    ) -> some View {
        VStack(spacing: AppSpacing.sm) {
            Text(title)
                .font(AppTypography.caption)
                .foregroundStyle(AppColors.inkSoft)
            inner()
        }
        .frame(maxWidth: .infinity)
        .padding(AppSpacing.sm)
    }
}
#endif
