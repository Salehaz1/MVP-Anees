import Foundation

/// Arabic text handling the games share.
///
/// Three problems keep coming back across the six games, and solving them once
/// is what keeps them from being solved three different ways:
///
/// 1. **Hamza and alef.** A child typing أسد for اسد has spelled the word. Every
///    guess is compared on a folded form so the puzzle rewards knowing the word
///    rather than knowing where the hamza sits.
/// 2. **Harakat are not letters.** A vowelled word has twice as many scalars as
///    it has letters, so anything that counts, shuffles, or slices letters must
///    strip the marks first or it produces empty tiles.
/// 3. **Letters change shape.** ع، عـ، ـعـ، ـع are one letter, and a game about
///    recognising letters is only honest if it shows all four.
enum GamesArabic {

    /// The 28 letters, in alphabetical order.
    ///
    /// Hamza carriers (أ إ آ ؤ ئ) and ة are deliberately absent: they are folded
    /// into their base letter by `fold(_:)`, so a keyboard that offered them
    /// would have keys that can never be the answer.
    static let alphabet: [Character] = [
        "ا", "ب", "ت", "ث", "ج", "ح", "خ", "د", "ذ", "ر",
        "ز", "س", "ش", "ص", "ض", "ط", "ظ", "ع", "غ", "ف",
        "ق", "ك", "ل", "م", "ن", "ه", "و", "ي",
    ]

    /// The vowel marks a child meets first, in teaching order.
    ///
    /// Declared as scalars first, and only then as `Character`s.
    ///
    /// This is not pedantry — it is the whole reason vowelled Arabic needs care
    /// in Swift. A `Character` is a grapheme cluster, so `Array("قَمَر")` is
    /// `["قَ", "مَ", "ر"]`: the marks are *inside* the letters and comparing a
    /// `Character` against a bare fatḥa never matches. Anything that walks a
    /// vowelled word has to walk `unicodeScalars`. The `Character` forms below
    /// are for the call sites that hold one mark on its own — a button label, a
    /// name — where a lone combining mark is its own cluster and the comparison
    /// is safe.
    static let harakatScalars: [Unicode.Scalar] = [
        "\u{064E}", "\u{064F}", "\u{0650}", "\u{0652}",
    ]

    static let harakat: [Character] = harakatScalars.map(Character.init)

    /// Every combining mark Arabic writes above or below the line.
    ///
    /// Covers the harakat, tanween, shadda, sukun, and the superscript alef —
    /// the range U+064B…U+0652 plus U+0670.
    static let diacriticScalars: Set<Unicode.Scalar> = [
        "\u{064B}", "\u{064C}", "\u{064D}", "\u{064E}", "\u{064F}",
        "\u{0650}", "\u{0651}", "\u{0652}", "\u{0670}",
    ]

    static let diacritics: Set<Character> = Set(diacriticScalars.map(Character.init))

    /// Strips every vowel mark, leaving the skeleton a child sees on a tile.
    ///
    /// Filters scalars, not characters. Filtering characters silently returns
    /// the input unchanged, because no `Character` in a vowelled word *is* a
    /// mark — each one merely contains one.
    static func stripDiacritics(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars where !diacriticScalars.contains(scalar) {
            scalars.append(scalar)
        }
        return String(scalars)
    }

    /// The letters of a word, with marks removed and spaces dropped.
    ///
    /// This — not `Array(word)` — is what a game should shuffle, count, or lay
    /// out as tiles. Safe to read as `Character`s: the marks are gone by the
    /// time this splits, so one character is one letter.
    static func letters(of word: String) -> [Character] {
        Array(stripDiacritics(word).filter { !$0.isWhitespace })
    }

    /// Folds spelling variants onto one letter so a guess is judged on the word,
    /// not on orthographic detail a seven-year-old has not been taught yet.
    ///
    ///     أ إ آ ٱ → ا      ة → ه      ى → ي      ؤ → و      ئ → ي
    static func fold(_ character: Character) -> Character {
        switch character {
        case "\u{0623}", "\u{0625}", "\u{0622}", "\u{0671}": return "ا"
        case "\u{0629}": return "ه"
        case "\u{0649}": return "ي"
        case "\u{0624}": return "و"
        case "\u{0626}": return "ي"
        default: return character
        }
    }

    /// The folded, unvowelled form of a whole word. Two words compare equal here
    /// exactly when a child would call them the same word.
    static func fold(_ text: String) -> String {
        String(letters(of: text).map(fold))
    }

    /// True when the letter appears in the word, ignoring hamza and harakat.
    static func word(_ word: String, contains letter: Character) -> Bool {
        fold(word).contains(fold(letter))
    }

    /// A letter drawn in the four positions it takes inside a word.
    ///
    /// Built with the zero-width joiner, which is how Arabic asks for a
    /// connected form in isolation: ZWJ before a letter gives its final shape,
    /// after it the initial shape, both the medial. `د` and its six
    /// non-connecting siblings simply render the same shape four times, which is
    /// itself the lesson — those letters never join to the left.
    enum LetterForm: String, CaseIterable, Identifiable {
        case isolated
        case initialForm
        case medial
        case finalForm

        var id: String { rawValue }

        /// What to call the shape, for VoiceOver and for the hunt's caption.
        var title: String {
            switch self {
            case .isolated:    return "منفرد"
            case .initialForm: return "في أول الكلمة"
            case .medial:      return "في وسط الكلمة"
            case .finalForm:   return "في آخر الكلمة"
            }
        }

        func render(_ letter: Character) -> String {
            let zwj = "\u{200D}"
            switch self {
            case .isolated:    return String(letter)
            case .initialForm: return "\(letter)\(zwj)"
            case .medial:      return "\(zwj)\(letter)\(zwj)"
            case .finalForm:   return "\(zwj)\(letter)"
            }
        }
    }

    /// The letters that never connect to the letter after them. Their four
    /// "forms" are two shapes, so a hunt round built from them is easier —
    /// which is why the easy levels use them.
    static let nonConnecting: Set<Character> = ["ا", "د", "ذ", "ر", "ز", "و"]

    /// The letter plus a fatḥa — what `LetterSpeaker` needs to say the letter's
    /// *sound* ("ba") rather than read out its alphabet name ("bāʾ").
    static func spokenForm(of letter: Character) -> String {
        "\(letter)\u{064E}"
    }

    /// A haraka's Arabic name, for the buttons in مغامرة الحركات.
    static func harakaName(_ mark: Character) -> String {
        switch mark {
        case "\u{064E}": return "فَتحة"
        case "\u{064F}": return "ضَمّة"
        case "\u{0650}": return "كَسرة"
        case "\u{0652}": return "سُكون"
        case "\u{0651}": return "شَدّة"
        case "\u{064B}": return "تنوين فتح"
        case "\u{064C}": return "تنوين ضم"
        case "\u{064D}": return "تنوين كسر"
        default: return String(mark)
        }
    }

    /// A haraka drawn on its own, carried by a dotted circle so it has something
    /// to sit on. A bare combining mark renders as a stray dot.
    static func harakaGlyph(_ mark: Character) -> String {
        "\u{25CC}\(mark)"
    }
}
