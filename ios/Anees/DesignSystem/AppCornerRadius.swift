import SwiftUI

/// Corner radius scale.
///
/// Anees rounds hard: soft corners read as friendly and approachable, and they
/// echo the mascot's rounded silhouette. Nothing in the child-facing UI uses
/// square corners.
enum AppCornerRadius {
    /// 8 — badges, small chips.
    static let sm: CGFloat = 8
    /// 12 — text fields, list rows.
    static let md: CGFloat = 12
    /// 16 — buttons.
    static let button: CGFloat = 16
    /// 24 — cards, the default for most surfaces.
    static let lg: CGFloat = 24
    /// 32 — large feature cards, sheets.
    static let xl: CGFloat = 32
    /// Fully rounded — avatars, pills, progress bars.
    static let pill: CGFloat = 999
}
