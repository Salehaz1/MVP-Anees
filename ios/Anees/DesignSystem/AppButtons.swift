import SwiftUI

// MARK: - Primary

/// Filled coral button. The single most important action on a screen.
///
/// Presses scale down slightly rather than dimming: young children read a
/// squash-and-stretch response as "the button worked" more reliably than an
/// opacity change.
struct PrimaryButtonStyle: ButtonStyle {
    var isEnabled: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AppTypography.button)
            .foregroundStyle(AppColors.onBrand)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            // minHeight, not height. Arabic labels at accessibility text sizes
            // need more than 60 points, and a fixed height truncates the label
            // rather than growing — which is exactly the user who cannot afford
            // to lose it.
            .frame(minHeight: AppSpacing.primaryButtonHeight)
            .padding(.vertical, AppSpacing.xs)
            .background(
                RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                    .fill(fill(isPressed: configuration.isPressed))
            )
            .appShadow(isEnabled ? .raised : .soft)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .appAnimation(AppMotion.press, value: configuration.isPressed, reduceMotion: reduceMotion)
            .contentShape(Rectangle())
    }

    private func fill(isPressed: Bool) -> Color {
        guard isEnabled else { return AppColors.inkFaint }
        return isPressed ? AppColors.coralDeep : AppColors.coral
    }
}

// MARK: - Secondary

/// Filled teal button. Supporting actions that still deserve weight —
/// "استمع", "سجّل مرة أخرى".
struct SecondaryButtonStyle: ButtonStyle {
    var isEnabled: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AppTypography.button)
            .foregroundStyle(AppColors.onBrand)
            .frame(maxWidth: .infinity)
            // minHeight, not height. Arabic labels at accessibility text sizes
            // need more than 60 points, and a fixed height truncates the label
            // rather than growing — which is exactly the user who cannot afford
            // to lose it.
            .frame(minHeight: AppSpacing.primaryButtonHeight)
            .padding(.vertical, AppSpacing.xs)
            .background(
                RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                    .fill(fill(isPressed: configuration.isPressed))
            )
            .appShadow(isEnabled ? .medium : .soft)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .appAnimation(AppMotion.press, value: configuration.isPressed, reduceMotion: reduceMotion)
            .contentShape(Rectangle())
    }

    private func fill(isPressed: Bool) -> Color {
        guard isEnabled else { return AppColors.inkFaint }
        return isPressed ? AppColors.tealDeep : AppColors.teal
    }
}

// MARK: - Tertiary

/// Outlined, low-emphasis button. "تخطّي", "إلغاء", and anything a child
/// should be able to find but not be pulled toward.
struct TertiaryButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AppTypography.button)
            .foregroundStyle(AppColors.ink)
            .frame(maxWidth: .infinity)
            // minHeight, not height. Arabic labels at accessibility text sizes
            // need more than 60 points, and a fixed height truncates the label
            // rather than growing — which is exactly the user who cannot afford
            // to lose it.
            .frame(minHeight: AppSpacing.primaryButtonHeight)
            .padding(.vertical, AppSpacing.xs)
            .background(
                RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                    .fill(configuration.isPressed ? AppColors.backgroundAlt : AppColors.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                    .strokeBorder(AppColors.border, lineWidth: 2)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .appAnimation(AppMotion.press, value: configuration.isPressed, reduceMotion: reduceMotion)
            .contentShape(Rectangle())
    }
}

// MARK: - Destructive

/// The one button that deletes something for good — "حذف الحساب نهائيًا".
/// Red, so it never reads as the screen's usual coral "next step".
struct DestructiveButtonStyle: ButtonStyle {
    var isEnabled: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AppTypography.button)
            .foregroundStyle(AppColors.onBrand)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .frame(minHeight: AppSpacing.primaryButtonHeight)
            .padding(.vertical, AppSpacing.xs)
            .background(
                RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                    .fill(isEnabled ? (configuration.isPressed ? AppColors.errorDeep : AppColors.error) : AppColors.inkFaint)
            )
            .appShadow(isEnabled ? .medium : .soft)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .appAnimation(AppMotion.press, value: configuration.isPressed, reduceMotion: reduceMotion)
            .contentShape(Rectangle())
    }
}

// MARK: - Icon

/// Circular icon-only button — close, replay, record.
///
/// Always pair with `.accessibilityLabel(_:)` at the call site: an icon button
/// with no label is invisible to VoiceOver.
struct IconButtonStyle: ButtonStyle {
    var tint: Color = AppColors.coral
    var background: Color = AppColors.surface

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: AppSpacing.iconButtonSize, height: AppSpacing.iconButtonSize)
            .background(Circle().fill(background))
            .appShadow(.soft)
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .appAnimation(AppMotion.press, value: configuration.isPressed, reduceMotion: reduceMotion)
            .contentShape(Circle())
    }
}

// MARK: - Convenience

extension ButtonStyle where Self == PrimaryButtonStyle {
    /// `Button("ابدأ") { }.buttonStyle(.appPrimary)`
    static var appPrimary: PrimaryButtonStyle { PrimaryButtonStyle() }
    static func appPrimary(isEnabled: Bool) -> PrimaryButtonStyle {
        PrimaryButtonStyle(isEnabled: isEnabled)
    }
}

extension ButtonStyle where Self == SecondaryButtonStyle {
    static var appSecondary: SecondaryButtonStyle { SecondaryButtonStyle() }
    static func appSecondary(isEnabled: Bool) -> SecondaryButtonStyle {
        SecondaryButtonStyle(isEnabled: isEnabled)
    }
}

extension ButtonStyle where Self == TertiaryButtonStyle {
    static var appTertiary: TertiaryButtonStyle { TertiaryButtonStyle() }
}

extension ButtonStyle where Self == DestructiveButtonStyle {
    static func appDestructive(isEnabled: Bool) -> DestructiveButtonStyle {
        DestructiveButtonStyle(isEnabled: isEnabled)
    }
}

extension ButtonStyle where Self == IconButtonStyle {
    static var appIcon: IconButtonStyle { IconButtonStyle() }
    static func appIcon(tint: Color, background: Color = AppColors.surface) -> IconButtonStyle {
        IconButtonStyle(tint: tint, background: background)
    }
}
