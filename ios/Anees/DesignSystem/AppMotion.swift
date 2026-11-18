import SwiftUI

/// Motion, and how to switch it off.
///
/// Every animation in Anees is short and functional — a press that squashes, a
/// screen that fades in. None is decorative, so none is removed outright when
/// Reduce Motion is on; they are replaced with an instant change.
///
/// This matters more than usual for the audience. Reduce Motion is commonly
/// enabled for vestibular sensitivity, and it is also enabled by parents for
/// children who find movement distracting — which is the same child this app is
/// trying to hold the attention of.
enum AppMotion {
    /// The press response on buttons and cards.
    static let press = Animation.spring(response: 0.3, dampingFraction: 0.6)
    /// A card or tile settling.
    static let settle = Animation.spring(response: 0.3, dampingFraction: 0.7)
    /// A screen or section changing.
    static let transition = Animation.easeInOut(duration: 0.25)
    /// A value ticking over — a progress bar, a score.
    static let value = Animation.easeOut(duration: 0.35)
    /// Picking the owl up. Under-damped on purpose: the little overshoot is
    /// what tells a child the owl noticed being touched.
    static let grab = Animation.spring(response: 0.28, dampingFraction: 0.55)
    /// The orbit coming to rest on a bubble, and the owl going back to the
    /// middle. Slower than `settle` because it covers real distance, and one
    /// bounce rather than none so the ring reads as having weight.
    static let orbitSnap = Animation.spring(response: 0.5, dampingFraction: 0.68)
}

extension View {
    /// Applies an animation unless the system asks for less motion.
    ///
    /// Passing `nil` to `.animation(_:value:)` makes the change instant rather
    /// than skipping it, so state still updates — the screen simply arrives
    /// there without travelling.
    func appAnimation<V: Equatable>(
        _ animation: Animation?,
        value: V,
        reduceMotion: Bool
    ) -> some View {
        self.animation(reduceMotion ? nil : animation, value: value)
    }
}

/// Reads the Reduce Motion setting.
///
/// A property wrapper rather than an environment read at each call site, so a
/// view that animates cannot forget to check it.
@propertyWrapper
struct ReduceMotion: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var wrappedValue: Bool { reduceMotion }
}
