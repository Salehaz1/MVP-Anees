import SwiftUI

/// Spacing scale, built on a 4pt grid.
///
/// Child-facing layouts are deliberately airier than an adult app's: generous
/// spacing is what keeps large touch targets from colliding, and it gives each
/// activity card room to read as its own object rather than part of a list.
enum AppSpacing {
    /// 4 — icon-to-label, inside badges.
    static let xs: CGFloat = 4
    /// 8 — tight stacks, chip padding.
    static let sm: CGFloat = 8
    /// 16 — default padding inside cards and buttons.
    static let md: CGFloat = 16
    /// 20 — standard screen side margin.
    static let screenMargin: CGFloat = 20
    /// 24 — gap between cards, section inner padding.
    static let lg: CGFloat = 24
    /// 32 — gap between sections.
    static let xl: CGFloat = 32
    /// 48 — above a primary call to action, below a screen title.
    static let xxl: CGFloat = 48

    // MARK: - Touch targets
    //
    // Apple's HIG floor is 44pt. Children have less precise motor control and
    // often tap one-handed while holding the device, so Anees raises the floor.

    /// Minimum height for any tappable control. Above the 44pt HIG minimum on purpose.
    static let minTouchTarget: CGFloat = 56
    /// Height of a full-width primary button.
    static let primaryButtonHeight: CGFloat = 60
    /// Side length of a square icon button.
    static let iconButtonSize: CGFloat = 56
}
