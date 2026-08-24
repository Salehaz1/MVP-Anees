import SwiftUI

// MARK: - Base card

/// The standard Anees surface: white fill, heavy rounding, warm shadow.
struct CardModifier: ViewModifier {
    var padding: CGFloat = AppSpacing.md
    var cornerRadius: CGFloat = AppCornerRadius.lg
    var shadow: AppShadow = .soft
    var fill: Color = AppColors.surface

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(fill)
            )
            .appShadow(shadow)
    }
}

extension View {
    /// Wraps content in the standard Anees card surface.
    func appCard(
        padding: CGFloat = AppSpacing.md,
        cornerRadius: CGFloat = AppCornerRadius.lg,
        shadow: AppShadow = .soft,
        fill: Color = AppColors.surface
    ) -> some View {
        modifier(CardModifier(
            padding: padding,
            cornerRadius: cornerRadius,
            shadow: shadow,
            fill: fill
        ))
    }
}

// MARK: - Activity card

/// A learning-module tile for the home screen.
///
/// Layout is intentionally icon-leading: a child who cannot yet read the label
/// still recognises the activity by its accent colour and glyph. `HStack`
/// resolves leading/trailing per layout direction, so this mirrors correctly in
/// RTL without a second code path.
struct ActivityCard: View {
    let title: String
    let subtitle: String
    let icon: String
    let accent: Color
    var isLocked: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: AppSpacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                        .fill(accent.opacity(0.15))
                        .frame(width: 56, height: 56)

                    Image(systemName: isLocked ? AppIcons.lock : icon)
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(accent)
                }

                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    Text(title)
                        .font(AppTypography.headline)
                        .foregroundStyle(AppColors.ink)

                    Text(subtitle)
                        .font(AppTypography.callout)
                        .foregroundStyle(AppColors.inkSoft)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: AppSpacing.minTouchTarget)
        }
        .buttonStyle(CardButtonStyle())
        .opacity(isLocked ? 0.55 : 1.0)
        .disabled(isLocked)
        .accessibilityLabel(Text("\(title). \(subtitle)"))
    }
}

/// Press behaviour for any full-card tap target.
struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .appCard(padding: AppSpacing.md, shadow: configuration.isPressed ? .soft : .medium)
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}

// MARK: - Stat card

/// A single number with a label — points, streak days, completed stories.
struct StatCard: View {
    let value: String
    let label: String
    let icon: String
    let accent: Color

    var body: some View {
        VStack(spacing: AppSpacing.sm) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(accent)

            Text(value)
                .font(AppTypography.numeral)
                .foregroundStyle(AppColors.ink)

            Text(label)
                .font(AppTypography.caption)
                .foregroundStyle(AppColors.inkSoft)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .appCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(label): \(value)"))
    }
}

// MARK: - Progress bar

/// Rounded progress track.
///
/// Fills from the leading edge, which is the *right* edge in Arabic. The
/// explicit `alignment` on the overlay is what makes that work — a plain
/// `.leading` frame would fill from the left and read backwards to an Arabic
/// speaker.
struct AppProgressBar: View {
    /// Clamped to 0...1.
    let progress: Double
    var tint: Color = AppColors.coral
    var height: CGFloat = 12

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(AppColors.backgroundAlt)

                Capsule()
                    .fill(tint)
                    .frame(width: geometry.size.width * clamped)
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel(Text("التقدم"))
        .accessibilityValue(Text("\(Int(clamped * 100)) بالمئة"))
    }

    private var clamped: Double {
        min(max(progress, 0), 1)
    }
}
