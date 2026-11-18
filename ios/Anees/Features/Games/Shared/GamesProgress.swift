import Foundation
import SwiftUI

/// Local progress for مجموعة الألعاب: best stars, best score, and rounds played.
///
/// Deliberately separate from the app's points, streak, and level, and stored in
/// `UserDefaults` under its own `anees.games.` prefix. Two reasons:
///
/// 1. **Nothing existing may change.** The child's points come from the backend
///    and are awarded for graded work. A game a child can replay twenty times
///    must not be able to move that number.
/// 2. **A game has to work on the plane.** The section never calls the network,
///    so its progress cannot depend on a response arriving.
///
/// It is a per-device record of "how well did I do at this game", which is the
/// thing a six-year-old actually wants to see again tomorrow.
///
/// Per device, but **per child**: every record is stored under the child's id.
/// It was not at first — the keys carried no child at all, so two siblings
/// sharing a phone shared one set of stars, and the younger one opened the hub
/// to find every game already finished. Records written before this are left
/// where they were; there is no telling which child earned them.
@MainActor
final class GamesProgress: ObservableObject {

    /// Bumped whenever a record changes, so the hub redraws its badges.
    @Published private(set) var revision = 0

    /// Whether the games buzz back. On by default.
    ///
    /// Lives here rather than as a loose flag on `GamesFeedback` because a
    /// preference a child turns off should still be off tomorrow, and this is
    /// already the type that owns the section's stored state. Setting it pushes
    /// the value down to `GamesFeedback`, which is what the six games actually
    /// read — so no game has to know the preference exists.
    @Published var isHapticsOn: Bool {
        didSet {
            defaults.set(isHapticsOn, forKey: Self.prefix + "haptics")
            GamesFeedback.isMuted = !isHapticsOn
        }
    }

    private let defaults: UserDefaults
    private nonisolated static let prefix = "anees.games."
    /// Where this child's records live. Without a child — previews, and the
    /// probe's own tests — it is the bare prefix.
    private let recordPrefix: String

    init(childId: String? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.recordPrefix = Self.recordPrefix(forChild: childId)
        // `bool(forKey:)` is false for a key that was never written, and the
        // default here is on — so the absence of the key is stored as a yes
        // rather than read as a no.
        let key = Self.prefix + "haptics"
        if defaults.object(forKey: key) == nil {
            defaults.set(true, forKey: key)
        }
        isHapticsOn = defaults.bool(forKey: key)
        GamesFeedback.isMuted = !isHapticsOn
    }

    /// The key prefix for one child's records.
    ///
    /// The haptics preference is deliberately not under it: whether the phone
    /// buzzes is a fact about the phone.
    nonisolated static func recordPrefix(forChild childId: String?) -> String {
        guard let childId, !childId.isEmpty else { return prefix }
        return prefix + "child." + childId + "."
    }

    // MARK: - Reading

    /// Best stars earned in a game, 0…3.
    func stars(for game: MiniGame) -> Int {
        defaults.integer(forKey: recordPrefix + "stars." + game.rawValue)
    }

    /// Best score in a game, in whatever unit that game counts.
    func bestScore(for game: MiniGame) -> Int {
        defaults.integer(forKey: recordPrefix + "best." + game.rawValue)
    }

    /// How many rounds of a game this child has finished on this device.
    func rounds(for game: MiniGame) -> Int {
        defaults.integer(forKey: recordPrefix + "rounds." + game.rawValue)
    }

    /// Stars across every game — the number on the hub's hero band.
    var totalStars: Int {
        MiniGame.allCases.reduce(0) { $0 + stars(for: $1) }
    }

    /// The ceiling `totalStars` is climbing towards.
    var possibleStars: Int { MiniGame.allCases.count * 3 }

    /// True before a game has ever been finished, so the hub can mark it "جديد".
    func isUnplayed(_ game: MiniGame) -> Bool { rounds(for: game) == 0 }

    // MARK: - Writing

    /// Records a finished round. Only improvements are kept — a bad round never
    /// takes away a star a child has already earned.
    func record(_ game: MiniGame, score: Int, stars newStars: Int) {
        let roundsKey = recordPrefix + "rounds." + game.rawValue
        defaults.set(defaults.integer(forKey: roundsKey) + 1, forKey: roundsKey)

        let starsKey = recordPrefix + "stars." + game.rawValue
        if newStars > defaults.integer(forKey: starsKey) {
            defaults.set(min(newStars, 3), forKey: starsKey)
        }

        let scoreKey = recordPrefix + "best." + game.rawValue
        if score > defaults.integer(forKey: scoreKey) {
            defaults.set(score, forKey: scoreKey)
        }

        revision += 1
    }

    /// Every games record on the device, for every child, and the haptics
    /// preference — after the account is deleted.
    nonisolated static func removeAllRecords(defaults: UserDefaults) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            defaults.removeObject(forKey: key)
        }
    }

    /// Clears this child's games records. Nothing in the app calls this today; it exists
    /// so a future "ابدأ من جديد" cannot be written as a loop over raw keys.
    func resetAll() {
        for game in MiniGame.allCases {
            defaults.removeObject(forKey: recordPrefix + "stars." + game.rawValue)
            defaults.removeObject(forKey: recordPrefix + "best." + game.rawValue)
            defaults.removeObject(forKey: recordPrefix + "rounds." + game.rawValue)
        }
        revision += 1
    }
}

/// How many stars a round earned, from a 0…1 fraction of a perfect round.
///
/// One rule for six games, so a child learns what two stars means once. The
/// bands are generous on purpose: three stars should be reachable, not rare.
func gamesStars(forFraction fraction: Double) -> Int {
    switch fraction {
    case 0.9...:     return 3
    case 0.65..<0.9: return 2
    case 0.3..<0.65: return 1
    default:         return 0
    }
}
