import Foundation

#if os(iOS)
import UIKit
#endif

/// Haptic punctuation for the games.
///
/// A six-year-old playing with the volume off still needs to know a tap landed.
/// Colour alone does not carry that — it is also the one channel a colour-blind
/// child cannot read — so every correct/wrong moment in the section is spoken in
/// touch as well as in colour and in words.
///
/// Wrapped rather than called directly because `UIKit` does not exist on the
/// macOS SDK that `scripts/typecheck-ios.sh` and `scripts/verify-logic.sh`
/// compile against, and a game's logic has to stay verifiable there.
enum GamesFeedback {

    enum Note {
        /// A letter placed, a card flipped — the smallest confirmation.
        case tap
        /// A letter landed in the right place.
        case correct
        /// A guess was wrong. Gentle: this is not an alarm.
        case wrong
        /// The round is over and it went well.
        case win
        /// The round ran out of lives or time.
        case lose
    }

    /// True while feedback is muted for the session.
    ///
    /// Read by every call below, so muting is one flag rather than a check each
    /// game has to remember. Not persisted — a fresh launch starts unmuted,
    /// matching how the rest of the app treats sound.
    static var isMuted = false

    static func play(_ note: Note) {
        guard !isMuted else { return }
        #if os(iOS)
        switch note {
        case .tap:
            impact(.light)
        case .correct:
            impact(.medium)
        case .wrong:
            notify(.warning)
        case .win:
            notify(.success)
        case .lose:
            impact(.soft)
        }
        #endif
    }

    #if os(iOS)
    private static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.prepare()
        generator.impactOccurred()
    }

    private static func notify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(type)
    }
    #endif
}
