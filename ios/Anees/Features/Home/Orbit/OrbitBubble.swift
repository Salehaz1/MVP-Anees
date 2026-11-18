import SwiftUI

/// One activity on the ring.
///
/// `Animatable`, and that is the point of the type. The ring turns by changing
/// one number — its rotation — and SwiftUI animates a changed number by
/// interpolating whatever was computed *from* it. Computed here, that would be
/// an x/y offset, and interpolating an offset moves a bubble in a straight
/// line: a 120° turn would cut across the middle of the ring and through the
/// owl. Making the angle itself the animatable value means every frame of a
/// spring gets its own angle, and the bubble stays on the circle.
///
/// The same reasoning puts `emphasis` and `launch` in the animatable data. The
/// bubble's scale depends on all three, and anything left out would be read
/// at its final value on the first frame and pop.
struct OrbitBubble: View, Animatable {
    let module: LearningModule
    let diameter: CGFloat
    /// Centre of the ring to the centre of this bubble.
    let radius: CGFloat
    let geometry: OrbitGeometry
    /// Degrees clockwise from twelve o'clock.
    var angle: Double
    /// 0…1 — how strongly the focus slot raises whatever is on it.
    var emphasis: Double
    /// 0…1 — the owl is flying into this bubble.
    var launch: Double
    let isSelected: Bool
    /// The ring is laid out left-to-right so that its geometry is in screen
    /// coordinates. The label and glyph inside a bubble are still Arabic.
    let readingDirection: LayoutDirection
    let action: () -> Void

    var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
        get { AnimatablePair(angle, AnimatablePair(emphasis, launch)) }
        set {
            angle = newValue.first
            emphasis = newValue.second.first
            launch = newValue.second.second
        }
    }

    var body: some View {
        let focus = geometry.focus(at: angle) * emphasis
        let direction = OrbitGeometry.unitOffset(at: angle)
        let scale: CGFloat = 1
            + OrbitMetrics.focusBoost * CGFloat(focus)
            + OrbitMetrics.launchBoost * CGFloat(launch)

        Button(action: action) {
            OrbitBubbleFace(module: module, diameter: diameter, isSelected: isSelected)
                .environment(\.layoutDirection, readingDirection)
        }
        .buttonStyle(OrbitBubbleStyle())
        .scaleEffect(scale)
        .offset(x: direction.width * radius, y: direction.height * radius)
        // The raised bubble overlaps its neighbours' shadows, so it has to be
        // drawn after them.
        .zIndex(focus + launch)
        .accessibilityLabel(Text("\(module.title). \(module.subtitle)"))
        .accessibilityHint(Text("افتح النشاط"))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Face

/// What a bubble looks like, with no idea where it is.
///
/// Sized entirely from `diameter`, because the ring is drawn at a different
/// size on every phone and a bubble whose glyph stayed at a fixed point size
/// would be mostly icon on a small one and mostly empty on a large one. That
/// is also why the fonts here are computed rather than taken from the type
/// scale: this is a drawing with a word in it, not a row of text.
struct OrbitBubbleFace: View {
    let module: LearningModule
    let diameter: CGFloat
    let isSelected: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.lockedModules) private var lockedModules

    private var isLocked: Bool { lockedModules.contains(module) }

    var body: some View {
        VStack(spacing: diameter * 0.03) {
            ModuleIllustration(module: module)
                .frame(width: diameter * 0.46, height: diameter * 0.42)

            Text(module.title)
                .font(.system(size: diameter * 0.135, weight: .semibold, design: .rounded))
                .foregroundStyle(AppColors.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, diameter * 0.07)
        .frame(width: diameter, height: diameter)
        .background(surface)
        // On the rim, at the lower corner on the side Arabic reads toward.
        // Dead centre at the bottom is where the owl's head is.
        .overlay(alignment: .bottomTrailing) { startBadge }
        // Opposite the play mark, so the two never sit on each other.
        .overlay(alignment: .topLeading) { lockBadge }
        .background(glow)
        .accessibilityValue(Text(isLocked ? "يحتاج وليّ الأمر" : ""))
        .appAnimation(AppMotion.settle, value: isSelected, reduceMotion: reduceMotion)
    }

    /// The disc: the module's pastel, lit from above, with a white rim.
    private var surface: some View {
        Circle()
            .fill(module.fill)
            .overlay(
                Circle().fill(
                    LinearGradient(
                        colors: [AppColors.surface.opacity(0.7), AppColors.surface.opacity(0)],
                        startPoint: .top,
                        endPoint: .center
                    )
                )
            )
            .overlay(
                Circle().strokeBorder(
                    AppColors.surface,
                    lineWidth: diameter * (isSelected ? 0.06 : 0.04)
                )
            )
            // Tinted with the module's own colour rather than the neutral warm
            // shadow the cards use, so each bubble sits in a pool of its hue.
            .shadow(
                color: module.accent.opacity(isSelected ? 0.4 : 0.22),
                radius: diameter * (isSelected ? 0.16 : 0.09),
                x: 0,
                y: diameter * 0.05
            )
    }

    /// The halo behind the chosen bubble.
    private var glow: some View {
        Circle()
            .fill(module.accent.opacity(0.16))
            .overlay(Circle().strokeBorder(module.accent.opacity(0.35), lineWidth: 2))
            .padding(-diameter * 0.1)
            .opacity(isSelected ? 1 : 0)
            .scaleEffect(isSelected ? 1 : 0.8)
    }

    /// The lock on an activity the family's plan does not include, or on
    /// every activity of a paused child. Tapping still opens it — to the
    /// locked screen, which says why and has the one button for a parent.
    @ViewBuilder
    private var lockBadge: some View {
        if isLocked {
            Image(systemName: AppIcons.lock)
                .font(.system(size: diameter * 0.1, weight: .bold))
                .foregroundStyle(AppColors.onBrand)
                .frame(width: diameter * 0.24, height: diameter * 0.24)
                .background(Circle().fill(AppColors.lockedAccent))
                .overlay(Circle().strokeBorder(AppColors.surface, lineWidth: 2))
                .accessibilityHidden(true)
        }
    }

    /// The "go" mark on the chosen bubble.
    ///
    /// A child who has turned the ring needs to be told the next move is a
    /// tap, and a glow alone does not say that. A play triangle does, to a
    /// child who cannot yet read the line of text underneath.
    private var startBadge: some View {
        Image(systemName: AppIcons.play)
            .font(.system(size: diameter * 0.11, weight: .bold))
            .foregroundStyle(AppColors.onBrand)
            .frame(width: diameter * 0.26, height: diameter * 0.26)
            .background(Circle().fill(AppColors.coral))
            .overlay(Circle().strokeBorder(AppColors.surface, lineWidth: 2))
            .opacity(isSelected ? 1 : 0)
            .scaleEffect(isSelected ? 1 : 0.4)
            .accessibilityHidden(true)
    }
}

/// A bubble squashes under a finger, like every other pressable thing in Anees.
struct OrbitBubbleStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .appAnimation(AppMotion.press, value: configuration.isPressed, reduceMotion: reduceMotion)
            .contentShape(Circle())
    }
}

#Preview("Faces") {
    HStack(spacing: AppSpacing.lg) {
        OrbitBubbleFace(module: .reading, diameter: 96, isSelected: false)
        OrbitBubbleFace(module: .reading, diameter: 96, isSelected: true)
        OrbitBubbleFace(module: .story, diameter: 96, isSelected: false)
    }
    .padding(AppSpacing.xl)
    .background(AppColors.background)
    .aneesRightToLeft()
}
