import SwiftUI

/// Elevation scale.
///
/// Shadows are tinted warm (a brown-grey drawn from `AppColors.ink`) rather than
/// neutral black. On the cream ground a pure-black shadow reads as grey haze and
/// dirties the palette; a warm shadow keeps cards feeling like paper on a desk.
struct AppShadow {
    let color: Color
    let radius: CGFloat
    let x: CGFloat
    let y: CGFloat

    /// Resting cards, list rows.
    static let soft = AppShadow(
        color: AppColors.ink.opacity(0.06), radius: 8, x: 0, y: 2
    )
    /// Default for activity cards on the home screen.
    static let medium = AppShadow(
        color: AppColors.ink.opacity(0.10), radius: 16, x: 0, y: 6
    )
    /// Primary buttons, floating elements, anything that should feel liftable.
    static let raised = AppShadow(
        color: AppColors.ink.opacity(0.14), radius: 24, x: 0, y: 10
    )
    /// Modals and sheets.
    static let overlay = AppShadow(
        color: AppColors.ink.opacity(0.20), radius: 32, x: 0, y: 16
    )
}

extension View {
    /// Applies one step of the Anees elevation scale.
    ///
    ///     card.appShadow(.medium)
    func appShadow(_ shadow: AppShadow) -> some View {
        self.shadow(
            color: shadow.color,
            radius: shadow.radius,
            x: shadow.x,
            y: shadow.y
        )
    }
}
