import SwiftUI

/// The games inside 🎮 مجموعة الألعاب.
///
/// One case per game, and everything the hub needs to draw a tile lives on the
/// case. Adding a game is: add a case, fill in the metadata the compiler then
/// demands, and add one line to `GamesDestination`. Nothing else in the app
/// knows this type exists, so a game can never reach outside the section.
///
/// The order is the order of the hub, and it is a teaching order rather than an
/// arbitrary one: letter recognition first, then building words from letters,
/// then meaning, then the two puzzles that need all three.
enum MiniGame: String, CaseIterable, Identifiable {
    /// صيد الحروف — spot one letter in all four of its written shapes.
    case letterHunt
    /// رتّب الحروف — put scrambled letters back in order, right to left.
    case scramble
    /// ذاكرة الكلمات — match a word to what it means.
    case memory
    /// أنقذ البالون — guess the word one letter at a time.
    case balloon
    /// كلمتي — deduce a hidden word from coloured clues.
    case wordGuess
    /// مغامرة الحركات — choose the vowel mark that makes the word.
    case harakat

    var id: String { rawValue }

    var title: String {
        switch self {
        case .letterHunt: return "صيد الحروف"
        case .scramble:   return "رتّب الحروف"
        case .memory:     return "ذاكرة الكلمات"
        case .balloon:    return "أنقذ البالون"
        case .wordGuess:  return "كلمتي"
        case .harakat:    return "مغامرة الحركات"
        }
    }

    /// One line, on the tile, under the title.
    var subtitle: String {
        switch self {
        case .letterHunt: return "اعرف الحرف بكل أشكاله"
        case .scramble:   return "اصنع الكلمة حرفًا حرفًا"
        case .memory:     return "طابق الكلمة بمعناها"
        case .balloon:    return "خمّن الكلمة قبل أن يهبط"
        case .wordGuess:  return "ست محاولات لكلمة واحدة"
        case .harakat:    return "فتحة، ضمة، كسرة أم سكون؟"
        }
    }

    /// The longer line on the game's own start screen.
    var brief: String {
        switch self {
        case .letterHunt:
            return "سيظهر لك حرف، ثم شبكة مليئة بالحروف. المسها كلها قبل أن ينتهي الوقت — وانتبه، الحرف يغيّر شكله في أول الكلمة ووسطها وآخرها!"
        case .scramble:
            return "الحروف اختلطت! رتّبها من اليمين إلى اليسار لتصنع الكلمة. عندك تلميح وصورة تساعدك."
        case .memory:
            return "اقلب بطاقتين في كل مرة، واجمع كل كلمة مع صورتها. كلما قلّت محاولاتك زادت نجومك."
        case .balloon:
            return "البالون يحمل كلمة سرّية. كل حرف خاطئ ينقص هواءه، وكل حرف صحيح يظهر في مكانه. أنقذه قبل أن يهبط!"
        case .wordGuess:
            return "خمّن الكلمة في ست محاولات. الأخضر يعني الحرف في مكانه الصحيح، والبرتقالي يعني أنه في الكلمة لكن في مكان آخر."
        case .harakat:
            return "الحركة اختفت من الكلمة! استمع، وانظر إلى المعنى، ثم اختر الحركة الصحيحة للحرف الملوّن."
        }
    }

    /// What the game actually teaches. Shown to the child on the start screen,
    /// and the reason each game is in the section at all.
    var skill: String {
        switch self {
        case .letterHunt: return "تمييز الحروف"
        case .scramble:   return "تركيب الكلمات"
        case .memory:     return "المفردات"
        case .balloon:    return "تهجئة الكلمات"
        case .wordGuess:  return "الإملاء والتفكير"
        case .harakat:    return "الحركات والنطق"
        }
    }

    var emoji: String {
        switch self {
        case .letterHunt: return "🔎"
        case .scramble:   return "🧩"
        case .memory:     return "🧠"
        case .balloon:    return "🎈"
        case .wordGuess:  return "🟩"
        case .harakat:    return "✨"
        }
    }

    var fill: Color {
        switch self {
        case .letterHunt: return GamesPalette.huntFill
        case .scramble:   return GamesPalette.scrambleFill
        case .memory:     return GamesPalette.memoryFill
        case .balloon:    return GamesPalette.balloonFill
        case .wordGuess:  return GamesPalette.wordGuessFill
        case .harakat:    return GamesPalette.harakatFill
        }
    }

    var accent: Color {
        switch self {
        case .letterHunt: return GamesPalette.huntAccent
        case .scramble:   return GamesPalette.scrambleAccent
        case .memory:     return GamesPalette.memoryAccent
        case .balloon:    return GamesPalette.balloonAccent
        case .wordGuess:  return GamesPalette.wordGuessAccent
        case .harakat:    return GamesPalette.harakatAccent
        }
    }

    /// The score with its unit, counted the way Arabic counts.
    ///
    /// "7 نقطة" is wrong in a way "7 point" is not: Arabic has five forms for a
    /// counted noun and picking the wrong one is the clearest sign a screen was
    /// translated rather than written. `arabicCounted` already encodes the rule
    /// for the rest of the app; the games use it too rather than concatenating a
    /// number onto a fixed word.
    func scoreLabel(_ value: Int) -> String {
        switch self {
        case .balloon:
            return value.arabicCounted(
                singular: "كلمة", dual: "كلمتان", plural: "كلمات", accusative: "كلمة"
            )
        default:
            return value.arabicCounted(
                singular: "نقطة", dual: "نقطتان", plural: "نقاط", accusative: "نقطة"
            )
        }
    }
}
