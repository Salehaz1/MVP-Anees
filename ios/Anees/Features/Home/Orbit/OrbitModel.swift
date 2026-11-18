import CoreGraphics
import Foundation

// The home screen's orbit, as arithmetic.
//
// Nothing in this file imports SwiftUI. The ring is six bubbles on a circle and
// an owl in the middle, and every question the screen asks — where is bubble 3
// right now, which one is nearest the top, where does the ring settle when the
// child lets go — is geometry with a right answer. Keeping it here means those
// answers are asserted by `scripts/logic-probe`, not eyeballed on a simulator.

// MARK: - Geometry

/// Angles on the ring.
///
/// Every angle is in degrees, measured **clockwise on screen from twelve
/// o'clock**. Twelve o'clock is the focus slot: the bubble sitting there is the
/// one the owl is pointing at. Screen-space rather than layout-space on
/// purpose — a circle has no leading edge, so the ring looks the same in Arabic
/// as it would anywhere else and only the labels inside it are right-to-left.
struct OrbitGeometry: Equatable, Sendable {
    /// Bubbles on the ring.
    let count: Int

    init(count: Int) {
        self.count = max(count, 1)
    }

    /// Degrees between neighbouring bubbles.
    var step: Double { 360 / Double(count) }

    /// Where bubble `index` sits once the ring has turned by `rotation`.
    func angle(of index: Int, rotation: Double) -> Double {
        Double(index) * step + rotation
    }

    /// The bubble nearest the focus slot.
    func focusedIndex(rotation: Double) -> Int {
        let slot = Int((-rotation / step).rounded())
        return ((slot % count) + count) % count
    }

    /// The nearest rotation that puts a bubble exactly on the focus slot.
    func snapped(_ rotation: Double) -> Double {
        (rotation / step).rounded() * step
    }

    /// Where the ring comes to rest after a release.
    ///
    /// `projected` is where the finger's momentum would carry it. A flick is
    /// allowed to carry the ring one bubble past where it was let go and no
    /// further: a six-year-old's release is rarely clean, and a ring that spins
    /// three places on a twitch selects something the child never aimed at.
    func settled(from rotation: Double, projected: Double) -> Double {
        let carried = min(max(projected, rotation - step), rotation + step)
        return snapped(carried)
    }

    /// The rotation that brings `index` to the focus slot, turning whichever
    /// way is shorter from where the ring is now.
    func rotation(focusing index: Int, from rotation: Double) -> Double {
        rotation + Self.shortestTurn(from: rotation, to: -Double(index) * step)
    }

    /// The starting position, reached the short way round.
    ///
    /// `rotation` accumulates — three full turns is 1080, not 0 — so going home
    /// by animating to a literal zero would unwind every turn the child ever
    /// made. This finds the equivalent of zero that is nearest.
    func home(from rotation: Double) -> Double {
        rotation + Self.shortestTurn(from: rotation, to: 0)
    }

    /// How much a bubble at `angle` is "the chosen one": 1 on the focus slot,
    /// falling to 0 one whole step away.
    ///
    /// A full step rather than half of one, so that midway between two bubbles
    /// both are partly raised and the hand-over between them is a cross-fade
    /// instead of a pop. Eased, because a linear ramp reads as mechanical.
    func focus(at angle: Double) -> Double {
        let distance = abs(Self.normalized(angle))
        let linear = max(0, 1 - distance / step)
        return linear * linear * (3 - 2 * linear)
    }

    /// Folds any angle into (-180, 180].
    static func normalized(_ degrees: Double) -> Double {
        var folded = degrees.truncatingRemainder(dividingBy: 360)
        if folded > 180 { folded -= 360 }
        if folded <= -180 { folded += 360 }
        return folded
    }

    /// The signed turn from one angle to another that never exceeds half a circle.
    static func shortestTurn(from start: Double, to end: Double) -> Double {
        normalized(end - start)
    }

    /// The point on a unit circle at `angle`, as an offset from the centre.
    /// Screen coordinates: x grows rightward, y grows downward.
    static func unitOffset(at angle: Double) -> CGSize {
        let radians = angle * .pi / 180
        return CGSize(width: sin(radians), height: -cos(radians))
    }
}

// MARK: - Metrics

/// Every size in the orbit, derived from the one number the screen provides:
/// the side of the square it has to fit in.
///
/// Proportions rather than points, because the same ring is drawn on an
/// iPhone SE and a Pro Max and a fixed bubble size is wrong on one of them.
struct OrbitMetrics: Equatable, Sendable {
    let side: CGFloat

    /// How much larger the bubble on the focus slot is drawn.
    static let focusBoost: CGFloat = 0.22
    /// The further growth while the owl is flying into it.
    static let launchBoost: CGFloat = 0.12
    /// Width over height of the mascot's artwork.
    static let owlAspect: CGFloat = 100.0 / 110.0
    /// How far the ring turns relative to the finger. At 1 the bubble on the
    /// focus slot moves exactly as fast as the finger; a little more than that
    /// means a comfortable thumb sweep reaches the next bubble.
    static let dragGain: Double = 1.5

    var bubbleDiameter: CGFloat { side * 0.265 }

    /// Centre of the ring to the centre of a bubble.
    var radius: CGFloat { (side - bubbleDiameter) / 2 - side * 0.015 }

    /// The mascot's height: whatever is left in the middle once the raised
    /// bubble on the focus slot has taken its share.
    var owlHeight: CGFloat {
        let raised = bubbleDiameter * (1 + Self.focusBoost)
        return max(2 * (radius - raised / 2) - side * 0.02, 0)
    }

    var owlWidth: CGFloat { owlHeight * Self.owlAspect }

    /// How far from the centre the owl can be pulled.
    var pullLimit: CGFloat { radius * 0.5 }

    /// Where the owl lands when it flies into the focused bubble.
    var perch: CGSize { CGSize(width: 0, height: -(radius + bubbleDiameter * 0.1)) }

    /// Degrees the ring turns for a horizontal drag of `width` points.
    func degrees(forDrag width: CGFloat) -> Double {
        guard radius > 0 else { return 0 }
        return Double(width / radius) * 180 / .pi * Self.dragGain
    }

    /// The owl's position for a finger that has travelled `translation`.
    ///
    /// Follows the finger one-to-one at first and then resists, never passing
    /// `pullLimit`. The owl is being pulled on an elastic from the middle of
    /// the ring, which is what keeps it reading as the ring's centre while it
    /// is somewhere else.
    func tethered(_ translation: CGSize) -> CGSize {
        let length = hypot(translation.width, translation.height)
        guard length > 0, pullLimit > 0 else { return .zero }
        let eased = pullLimit * (1 - exp(-length / pullLimit))
        let scale = eased / length
        return CGSize(width: translation.width * scale, height: translation.height * scale)
    }
}

// MARK: - Interaction

/// What the orbit is doing, and the only ways it is allowed to change.
///
/// A value type with mutating verbs rather than a view full of `@State`: the
/// view calls `grab`, `drag`, `release`, `focus`, `launch`, `reset`, wraps the
/// ones that should animate in `withAnimation`, and draws whatever results.
/// The rules — a tap is not a drag, a release always lands on a bubble, going
/// home takes the short way — are stated once, here, and run headless.
struct OrbitInteraction: Equatable {

    enum Phase: Equatable {
        /// Nothing is touching the owl.
        case resting
        /// The child is holding the owl.
        case held
        /// The owl is flying into the chosen bubble; the activity opens next.
        case launching
    }

    enum Release: Equatable {
        /// The finger barely moved. Treated as a tap on the owl.
        case tap
        /// The ring settled with this bubble on the focus slot.
        case snapped(Int)
    }

    /// Finger travel below this is a tap. Above Apple's 10pt hysteresis would
    /// swallow deliberate small drags; much below it and a child's unsteady
    /// press starts turning the ring.
    static let tapSlop: CGFloat = 8
    /// Finger travel over which the focused bubble grows to full size. Tied to
    /// distance rather than time so the growth is under the child's finger.
    static let engageDistance: CGFloat = 28

    let geometry: OrbitGeometry

    /// Degrees the ring has turned, clockwise. Accumulates across turns.
    private(set) var rotation: Double = 0
    /// The bubble the child has settled on, once there is one.
    private(set) var selectedIndex: Int?
    private(set) var phase: Phase = .resting
    /// The owl's displacement from the centre of the ring.
    private(set) var owlOffset: CGSize = .zero
    /// 0…1 — how strongly the bubble on the focus slot is raised. Zero in the
    /// starting state, where all six sit at the same size.
    private(set) var emphasis: Double = 0

    private var rotationAtGrab: Double = 0
    private var emphasisAtGrab: Double = 0
    private var selectionAtGrab: Int?
    private var travel: CGFloat = 0
    private var lastTranslation: CGSize = .zero

    init(geometry: OrbitGeometry) {
        self.geometry = geometry
    }

    /// The bubble currently nearest the focus slot.
    var focusedIndex: Int { geometry.focusedIndex(rotation: rotation) }

    /// True once the finger has moved far enough to be a drag, not a tap.
    var isTurning: Bool { phase == .held && travel > Self.tapSlop }

    // MARK: Holding the owl

    /// The finger has come down on the owl.
    mutating func grab() {
        guard phase == .resting else { return }
        phase = .held
        rotationAtGrab = rotation
        emphasisAtGrab = emphasis
        selectionAtGrab = selectedIndex
        travel = 0
        lastTranslation = .zero
    }

    /// The finger has moved to `translation` from where it came down.
    mutating func drag(translation: CGSize, metrics: OrbitMetrics) {
        guard phase == .held else { return }
        lastTranslation = translation
        travel = max(travel, hypot(translation.width, translation.height))
        owlOffset = metrics.tethered(translation)

        guard travel > Self.tapSlop else { return }
        // Now it is a drag. Whatever was selected is no longer being pointed
        // at — the ring is moving out from under it.
        selectedIndex = nil
        rotation = rotationAtGrab + metrics.degrees(forDrag: translation.width)
        emphasis = max(emphasisAtGrab, min(1, Double(travel / Self.engageDistance)))
    }

    /// The finger has lifted. `predicted` is where its momentum was heading;
    /// pass `nil` when the touch was taken away rather than released.
    @discardableResult
    mutating func release(predicted: CGSize? = nil, metrics: OrbitMetrics) -> Release {
        guard phase == .held else { return .tap }
        phase = .resting
        owlOffset = .zero

        guard travel > Self.tapSlop else {
            rotation = rotationAtGrab
            emphasis = emphasisAtGrab
            selectedIndex = selectionAtGrab
            return .tap
        }

        let projected = rotationAtGrab
            + metrics.degrees(forDrag: (predicted ?? lastTranslation).width)
        rotation = geometry.settled(from: rotation, projected: projected)
        selectedIndex = focusedIndex
        emphasis = 1
        return .snapped(focusedIndex)
    }

    // MARK: Choosing without dragging

    /// Turns the ring to bring `index` to the focus slot and selects it.
    mutating func focus(on index: Int) {
        guard phase == .resting, (0..<geometry.count).contains(index) else { return }
        rotation = geometry.rotation(focusing: index, from: rotation)
        selectedIndex = index
        emphasis = 1
    }

    /// Turns the ring by whole bubbles. Positive brings the next bubble
    /// clockwise-of-focus round to it. VoiceOver's stand-in for a drag.
    mutating func step(by bubbles: Int) {
        guard phase == .resting else { return }
        let count = geometry.count
        focus(on: (((focusedIndex + bubbles) % count) + count) % count)
    }

    // MARK: Entering and leaving an activity

    /// The owl flies into the selected bubble.
    mutating func launch(metrics: OrbitMetrics) {
        guard phase == .resting, selectedIndex != nil else { return }
        phase = .launching
        owlOffset = metrics.perch
    }

    /// Back to the starting state: owl in the middle, no selection, ring where
    /// it began.
    mutating func reset() {
        phase = .resting
        owlOffset = .zero
        selectedIndex = nil
        emphasis = 0
        rotation = geometry.home(from: rotation)
        travel = 0
        lastTranslation = .zero
    }
}
