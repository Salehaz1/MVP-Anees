import SwiftUI

/// Routes a mini-game to its screen.
///
/// The same job `ActivityDestination` does for the learning modules, and kept
/// separate from it for the reason this whole section is separate: the games are
/// an additive module, and nothing in `Features/Activities` should have to
/// change because a game was added. The `switch` is exhaustive, so a game added
/// to `MiniGame` cannot appear in the hub while quietly having no screen.
struct GamesDestination: View {
    let game: MiniGame

    var body: some View {
        switch game {
        case .letterHunt: LetterHuntGameView()
        case .scramble:   LetterScrambleGameView()
        case .memory:     WordMemoryGameView()
        case .balloon:    BalloonRescueGameView()
        case .wordGuess:  WordGuessGameView()
        case .harakat:    HarakatGameView()
        }
    }
}
