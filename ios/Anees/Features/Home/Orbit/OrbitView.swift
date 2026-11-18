import SwiftUI

/// The orbit: six activities on a ring, and the owl that turns it.
///
/// The child picks the owl up and carries it sideways; the ring turns with the
/// finger. Letting go drops the nearest activity onto the top of the ring and
/// marks it as chosen. Tapping the chosen activity — or the owl — sends the owl
/// flying into it, and the activity opens. Tapping any other activity does all
/// of that in one go.
///
/// This view owns the gestures and the drawing and nothing else. Every rule
/// about where things are and where they end up lives in `OrbitInteraction`,
/// and what an activity *is* stays with `LearningModule` and the caller's
/// `onOpen`. The orbit does not know how an activity is presented.
struct OrbitView: View {
    /// Clockwise from the top of the ring.
    let modules: [LearningModule]
    /// The side of the square the ring is drawn in.
    let side: CGFloat
    /// True while an activity is on screen. The orbit goes home when it turns
    /// false again.
    let isActivityOpen: Bool
    /// True while the owl is in the child's hand. The home screen scrolls, and
    /// a drag that starts on the owl must not also scroll the page.
    @Binding var isHoldingOwl: Bool
    let onOpen: (LearningModule) -> Void

    @State private var orbit: OrbitInteraction
    /// Each increment makes the owl hop once.
    @State private var hops = 0
    /// Each increment sends one ripple out from the middle of the ring.
    @State private var launches = 0
    @GestureState private var isTouchingOwl = false

    /// Shown until the child has turned the ring once. A hint that never goes
    /// away is furniture; this one is gone the first time it has worked.
    @AppStorage("home.orbit.hasTurnedRing") private var hasTurnedRing = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The direction the rest of the app reads in. The ring itself is laid out
    /// left-to-right — see `body` — and hands this back to the labels.
    @Environment(\.layoutDirection) private var readingDirection

    init(
        modules: [LearningModule],
        side: CGFloat,
        isActivityOpen: Bool,
        isHoldingOwl: Binding<Bool>,
        onOpen: @escaping (LearningModule) -> Void
    ) {
        self.modules = modules
        self.side = side
        self.isActivityOpen = isActivityOpen
        self._isHoldingOwl = isHoldingOwl
        self.onOpen = onOpen
        self._orbit = State(
            initialValue: OrbitInteraction(geometry: OrbitGeometry(count: modules.count))
        )
    }

    private var metrics: OrbitMetrics { OrbitMetrics(side: side) }

    var body: some View {
        VStack(spacing: AppSpacing.sm) {
            ZStack {
                OrbitRing(
                    geometry: orbit.geometry,
                    radius: metrics.radius,
                    side: side,
                    rotation: orbit.rotation
                )

                nest

                ForEach(Array(modules.enumerated()), id: \.element.id) { index, module in
                    OrbitBubble(
                        module: module,
                        diameter: metrics.bubbleDiameter,
                        radius: metrics.radius,
                        geometry: orbit.geometry,
                        angle: orbit.geometry.angle(of: index, rotation: orbit.rotation),
                        emphasis: orbit.emphasis,
                        launch: orbit.phase == .launching && orbit.selectedIndex == index ? 1 : 0,
                        isSelected: orbit.selectedIndex == index,
                        readingDirection: readingDirection
                    ) {
                        enter(index)
                    }
                }

                owl
            }
            .frame(width: side, height: side)
            // The ring is geometry, and its geometry is in screen coordinates:
            // clockwise is clockwise, and a finger moving toward three o'clock
            // moves the owl toward three o'clock. Under a right-to-left layout
            // SwiftUI mirrors x for offsets and shapes alike, which ran the
            // activities round the ring backwards and sent the owl the opposite
            // way to the finger carrying it. So the ring opts out, and gives
            // the reading direction back to the one thing in it that is read.
            .environment(\.layoutDirection, .leftToRight)
            // The ring is a diagram of the six activities, not a paragraph.
            // Its labels are sized from the bubbles and must stay inside them.
            .dynamicTypeSize(.large)

            hint
        }
        .sensoryFeedback(.selection, trigger: orbit.focusedIndex)
        .sensoryFeedback(.impact(weight: .light), trigger: orbit.phase == .held)
        .sensoryFeedback(.success, trigger: launches)
        .onChange(of: isActivityOpen) { _, isOpen in
            if !isOpen { comeHome() }
        }
        .onChange(of: isTouchingOwl) { _, isTouching in
            // `onEnded` is not called when the system takes a touch away — an
            // incoming call, a gesture from the screen edge. Without this the
            // owl would stay in the air, enlarged, wherever it was dropped.
            if !isTouching { letGo(predicted: nil) }
        }
    }

    // MARK: - The owl

    private var owl: some View {
        AneesOwl(mood: owlMood)
            .frame(width: metrics.owlWidth, height: metrics.owlHeight)
            // Shape and gesture go on before the owl is moved, so the area
            // that answers a finger travels with the drawing. Applied after
            // `offset`, they would stay behind in the middle of the ring.
            .contentShape(Circle())
            .gesture(carry)
            .keyframeAnimator(initialValue: CGFloat.zero, trigger: hops) { owl, lift in
                owl.offset(y: lift)
            } keyframes: { _ in
                SpringKeyframe(-metrics.owlHeight * 0.16, duration: 0.16, spring: .snappy)
                SpringKeyframe(0, duration: 0.45, spring: .bouncy)
            }
            .scaleEffect(owlScale)
            .rotationEffect(.degrees(owlLean))
            .offset(orbit.owlOffset)
            .zIndex(10)
            .accessibilityElement()
            .accessibilityLabel(Text("أنيس"))
            .accessibilityValue(Text(title(at: orbit.focusedIndex)))
            .accessibilityHint(Text("اسحب لأعلى أو لأسفل لتدوير الأنشطة، واضغط مرتين لفتح النشاط"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: turn(by: 1)
                case .decrement: turn(by: -1)
                @unknown default: break
                }
            }
            .accessibilityAction { enter(orbit.focusedIndex) }
    }

    private var owlMood: AneesOwl.Mood {
        switch orbit.phase {
        case .resting:   return .calm
        case .held:      return .excited
        case .launching: return .flying
        }
    }

    private var owlScale: CGFloat {
        switch orbit.phase {
        case .resting:   return 1
        case .held:      return 1.12
        // Small enough to sit inside the bubble it has flown into.
        case .launching: return 0.5
        }
    }

    /// The owl leans the way it is being carried.
    private var owlLean: Double {
        guard orbit.phase == .held, metrics.pullLimit > 0 else { return 0 }
        return Double(orbit.owlOffset.width / metrics.pullLimit) * 14
    }

    /// Where the owl lives. It stays put when the owl is carried off, which is
    /// what shows the child where the owl belongs and that it is coming back.
    private var nest: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [AppColors.surface, AppColors.surface.opacity(0)],
                        center: .center,
                        startRadius: metrics.owlHeight * 0.25,
                        endRadius: metrics.owlHeight * 0.62
                    )
                )
                .frame(width: metrics.owlHeight * 1.24, height: metrics.owlHeight * 1.24)

            // The owl's shadow on the ground.
            Ellipse()
                .fill(AppColors.ink.opacity(0.08))
                .frame(width: metrics.owlWidth * 0.5, height: metrics.owlHeight * 0.06)
                .offset(y: metrics.owlHeight * 0.47)
                .scaleEffect(orbit.phase == .resting ? 1 : 0.7)

            // One ring going outward each time the owl takes off.
            Circle()
                .strokeBorder(AppColors.turquoise, lineWidth: 3)
                .frame(width: metrics.owlHeight, height: metrics.owlHeight)
                .phaseAnimator(Ripple.allCases, trigger: launches) { ring, ripple in
                    ring.scaleEffect(ripple.scale).opacity(ripple.opacity)
                } animation: { ripple in
                    ripple == .gone ? .easeOut(duration: 0.5) : nil
                }
        }
        .accessibilityHidden(true)
    }

    private enum Ripple: CaseIterable {
        case waiting, started, gone

        var scale: CGFloat {
            switch self {
            case .waiting, .started: return 0.7
            case .gone:              return 1.5
            }
        }

        var opacity: Double {
            switch self {
            case .waiting, .gone: return 0
            case .started:        return 0.7
            }
        }
    }

    // MARK: - Hint

    private var hint: some View {
        // A non-breaking space when there is nothing to say, so the line keeps
        // its height and the progress card below does not jump.
        Text(hintText ?? "\u{00A0}")
            .font(AppTypography.caption)
            .foregroundStyle(AppColors.inkSoft)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .opacity(hintText == nil ? 0 : 1)
            .appAnimation(AppMotion.transition, value: hintText, reduceMotion: reduceMotion)
            .accessibilityHidden(hintText == nil)
    }

    private var hintText: String? {
        if orbit.phase == .resting, let chosen = orbit.selectedIndex {
            return "اضغط على \(title(at: chosen)) لتبدأ"
        }
        if !hasTurnedRing {
            return "اسحب أنيس يمينًا أو يسارًا لتدور الأنشطة"
        }
        return nil
    }

    private func title(at index: Int) -> String {
        modules.indices.contains(index) ? modules[index].title : ""
    }

    // MARK: - Carrying the owl

    private var carry: some Gesture {
        // Global, because the owl moves under the finger. Measured in its own
        // coordinate space, every point it travelled would be subtracted from
        // the next reading and it would shudder instead of following.
        //
        // No minimum distance: the owl has to react to being touched, before
        // the finger has gone anywhere.
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($isTouchingOwl) { _, isTouching, _ in
                isTouching = true
            }
            .onChanged { value in
                if orbit.phase == .resting {
                    isHoldingOwl = true
                    withAnimation(reduceMotion ? nil : AppMotion.grab) {
                        orbit.grab()
                    }
                }
                // Not animated. The ring and the owl are under the finger and
                // have to be exactly where it is, not on their way there.
                orbit.drag(translation: value.translation, metrics: metrics)
            }
            .onEnded { value in
                letGo(predicted: value.predictedEndTranslation)
            }
    }

    private func letGo(predicted: CGSize?) {
        guard orbit.phase == .held else { return }
        isHoldingOwl = false

        var outcome = OrbitInteraction.Release.tap
        withAnimation(reduceMotion ? nil : AppMotion.orbitSnap) {
            outcome = orbit.release(predicted: predicted, metrics: metrics)
        }

        switch outcome {
        case .snapped:
            hasTurnedRing = true
        case .tap:
            if let chosen = orbit.selectedIndex {
                enter(chosen)
            } else if !reduceMotion {
                // Nothing chosen yet, so a tap has nothing to open. The owl
                // still answers — a tap that does nothing at all teaches a
                // child the owl is not a thing you can touch.
                hops += 1
            }
        }
    }

    // MARK: - Entering and leaving

    /// Brings `index` to the top, sends the owl into it, and opens it.
    private func enter(_ index: Int) {
        guard orbit.phase == .resting, modules.indices.contains(index) else { return }
        let module = modules[index]
        launches += 1

        guard !reduceMotion else {
            orbit.focus(on: index)
            onOpen(module)
            return
        }

        withAnimation(AppMotion.orbitSnap) {
            orbit.focus(on: index)
            orbit.launch(metrics: metrics)
        } completion: {
            onOpen(module)
        }
    }

    private func turn(by bubbles: Int) {
        withAnimation(reduceMotion ? nil : AppMotion.orbitSnap) {
            orbit.step(by: bubbles)
        }
    }

    private func comeHome() {
        withAnimation(reduceMotion ? nil : AppMotion.orbitSnap) {
            orbit.reset()
        }
    }
}

// MARK: - Ring

/// The track the bubbles ride on.
///
/// A plain circle looks the same however far it has turned, so it carries a
/// bead between each pair of bubbles. The beads are what make the *ring* read
/// as turning, rather than six bubbles that happen to be moving.
struct OrbitRing: View {
    let geometry: OrbitGeometry
    let radius: CGFloat
    let side: CGFloat
    let rotation: Double

    var body: some View {
        ZStack {
            Circle()
                .stroke(AppColors.surface.opacity(0.85), lineWidth: side * 0.03)
                .appShadow(.soft)

            ForEach(0..<geometry.count, id: \.self) { index in
                Circle()
                    .fill(AppColors.amber.opacity(0.6))
                    .frame(width: side * 0.016, height: side * 0.016)
                    .offset(y: -radius)
                    .rotationEffect(.degrees((Double(index) + 0.5) * geometry.step))
            }
        }
        .frame(width: radius * 2, height: radius * 2)
        .rotationEffect(.degrees(rotation))
        .accessibilityHidden(true)
    }
}

#Preview {
    OrbitView(
        modules: LearningModule.available,
        side: 360,
        isActivityOpen: false,
        isHoldingOwl: .constant(false),
        onOpen: { _ in }
    )
    .padding(AppSpacing.lg)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(AppColors.background)
    .aneesRightToLeft()
}
