import Foundation

/// One word a game can be built around.
///
/// The same record feeds five of the six games, which is the point: a child who
/// unscrambles زرافة in رتّب الحروف meets it again as a card in ذاكرة الكلمات
/// and recognises it. Six separate lists would have made that coincidence
/// impossible.
struct GamesWord: Identifiable, Hashable {
    /// The plain spelling, as it appears on a tile.
    let text: String
    /// The vowelled spelling — what gets read aloud, and what a reveal shows.
    let vowelled: String
    let emoji: String
    /// A child-sized definition. Never contains the word itself.
    let hint: String
    let category: GamesCategory

    var id: String { text }

    /// Letters, with harakat and spaces removed.
    var letters: [Character] { GamesArabic.letters(of: text) }

    var letterCount: Int { letters.count }

    /// True when every letter is one of the 28 on the games keyboard.
    ///
    /// كلمتي spells its answer out of keyboard keys, so a word containing ة, ى,
    /// or a hamza carrier cannot be its answer — the child would have no key to
    /// press. The other games lay out real tiles and are unaffected, which is
    /// why this is a query rather than a filter on the bank itself.
    var isKeyboardSpellable: Bool {
        letters.allSatisfy { GamesArabic.alphabet.contains($0) }
    }
}

/// What a word is about. Doubles as the category hint in أنقذ البالون, so each
/// case reads as a clue rather than as a database label.
enum GamesCategory: String, CaseIterable, Identifiable {
    case fruit
    case vegetable
    case animal
    case place
    case object
    case food
    case nature
    case clothing
    case transport

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fruit:     return "فاكهة"
        case .vegetable: return "خضار"
        case .animal:    return "حيوان"
        case .place:     return "مكان"
        case .object:    return "شيء نستخدمه"
        case .food:      return "طعام أو شراب"
        case .nature:    return "من الطبيعة"
        case .clothing:  return "ملابس"
        case .transport: return "وسيلة تنقّل"
        }
    }

    var emoji: String {
        switch self {
        case .fruit:     return "🍎"
        case .vegetable: return "🥕"
        case .animal:    return "🐾"
        case .place:     return "🏠"
        case .object:    return "🧰"
        case .food:      return "🍽️"
        case .nature:    return "🌿"
        case .clothing:  return "👕"
        case .transport: return "🚗"
        }
    }
}

/// The offline word bank behind مجموعة الألعاب.
///
/// Deliberately local. Every other activity in Anees needs the backend because
/// only the backend can grade an essay or a photograph; a word puzzle does not,
/// and a games section that fails on a hotel wifi is a games section a child
/// stops opening. Nothing here calls the network, so nothing here can be
/// down — and no existing endpoint, model, or table is touched.
///
/// Words are drawn from the vocabulary the project already curated for the
/// Hangman prototype in `Game Center/`, extended to cover the letter counts the
/// puzzles need.
enum GamesWordBank {

    static let all: [GamesWord] = fruit + vegetables + animals + places
        + objects + food + nature + clothing + transport

    // MARK: - Categories

    static let fruit: [GamesWord] = [
        GamesWord(text: "تفاح", vowelled: "تُفّاح", emoji: "🍎",
                  hint: "فاكهة حمراء أو خضراء نأكلها كاملة", category: .fruit),
        GamesWord(text: "موز", vowelled: "مَوز", emoji: "🍌",
                  hint: "فاكهة صفراء طويلة نقشّرها", category: .fruit),
        GamesWord(text: "عنب", vowelled: "عِنَب", emoji: "🍇",
                  hint: "حبّات صغيرة في عنقود", category: .fruit),
        GamesWord(text: "بطيخ", vowelled: "بِطّيخ", emoji: "🍉",
                  hint: "فاكهة كبيرة حمراء من الداخل", category: .fruit),
        GamesWord(text: "كرز", vowelled: "كَرَز", emoji: "🍒",
                  hint: "حبّة حمراء صغيرة لها عود", category: .fruit),
        GamesWord(text: "رمان", vowelled: "رُمّان", emoji: "🍎",
                  hint: "فاكهة مليئة بحبّات حمراء", category: .fruit),
        GamesWord(text: "ليمون", vowelled: "لَيمون", emoji: "🍋",
                  hint: "فاكهة صفراء طعمها حامض", category: .fruit),
        GamesWord(text: "تمر", vowelled: "تَمر", emoji: "🌴",
                  hint: "ثمرة حلوة من النخلة", category: .fruit),
        GamesWord(text: "فراولة", vowelled: "فَراوِلة", emoji: "🍓",
                  hint: "فاكهة حمراء صغيرة عليها نقاط", category: .fruit),
        GamesWord(text: "خوخ", vowelled: "خَوخ", emoji: "🍑",
                  hint: "فاكهة ناعمة الوبر حلوة", category: .fruit),
    ]

    static let vegetables: [GamesWord] = [
        GamesWord(text: "جزر", vowelled: "جَزَر", emoji: "🥕",
                  hint: "خضار برتقالي يحبّه الأرنب", category: .vegetable),
        GamesWord(text: "بصل", vowelled: "بَصَل", emoji: "🧅",
                  hint: "يجعل العيون تدمع عند تقطيعه", category: .vegetable),
        GamesWord(text: "ثوم", vowelled: "ثوم", emoji: "🧄",
                  hint: "رائحته قوية ويُطبخ مع الطعام", category: .vegetable),
        GamesWord(text: "خيار", vowelled: "خِيار", emoji: "🥒",
                  hint: "خضار أخضر طويل بارد الطعم", category: .vegetable),
        GamesWord(text: "فلفل", vowelled: "فُلفُل", emoji: "🌶️",
                  hint: "خضار قد يكون حارًّا جدًّا", category: .vegetable),
        GamesWord(text: "ذرة", vowelled: "ذُرة", emoji: "🌽",
                  hint: "حبّات صفراء على عود", category: .vegetable),
        GamesWord(text: "طماطم", vowelled: "طَماطِم", emoji: "🍅",
                  hint: "خضار أحمر نصنع منه الصلصة", category: .vegetable),
        GamesWord(text: "بطاطا", vowelled: "بَطاطا", emoji: "🥔",
                  hint: "خضار ينمو تحت التراب", category: .vegetable),
    ]

    static let animals: [GamesWord] = [
        GamesWord(text: "فيل", vowelled: "فيل", emoji: "🐘",
                  hint: "أكبر حيوان في البر وله خرطوم", category: .animal),
        GamesWord(text: "نمر", vowelled: "نَمِر", emoji: "🐅",
                  hint: "حيوان مفترس على جلده بقع", category: .animal),
        GamesWord(text: "جمل", vowelled: "جَمَل", emoji: "🐫",
                  hint: "سفينة الصحراء وله سنام", category: .animal),
        GamesWord(text: "ديك", vowelled: "ديك", emoji: "🐓",
                  hint: "يصيح في الصباح الباكر", category: .animal),
        GamesWord(text: "سمك", vowelled: "سَمَك", emoji: "🐟",
                  hint: "يعيش في الماء ويسبح بزعانفه", category: .animal),
        GamesWord(text: "حصان", vowelled: "حِصان", emoji: "🐴",
                  hint: "حيوان سريع نركبه", category: .animal),
        GamesWord(text: "خروف", vowelled: "خَروف", emoji: "🐑",
                  hint: "حيوان صوفه دافئ", category: .animal),
        GamesWord(text: "غزال", vowelled: "غَزال", emoji: "🦌",
                  hint: "حيوان رشيق سريع الجري", category: .animal),
        GamesWord(text: "ثعلب", vowelled: "ثَعلَب", emoji: "🦊",
                  hint: "حيوان ماكر ذيله كثيف", category: .animal),
        GamesWord(text: "قنفذ", vowelled: "قُنفُذ", emoji: "🦔",
                  hint: "حيوان صغير مغطّى بالأشواك", category: .animal),
        GamesWord(text: "عصفور", vowelled: "عُصفور", emoji: "🐦",
                  hint: "طائر صغير يغرّد على الشجرة", category: .animal),
        GamesWord(text: "تمساح", vowelled: "تِمساح", emoji: "🐊",
                  hint: "زاحف كبير يعيش في النهر", category: .animal),
        GamesWord(text: "سنجاب", vowelled: "سِنجاب", emoji: "🐿️",
                  hint: "حيوان صغير يخبّئ الجوز", category: .animal),
        GamesWord(text: "ثعبان", vowelled: "ثُعبان", emoji: "🐍",
                  hint: "زاحف طويل بلا أرجل", category: .animal),
        GamesWord(text: "بطريق", vowelled: "بِطريق", emoji: "🐧",
                  hint: "طائر يسبح ولا يطير ويعيش في الثلج", category: .animal),
        GamesWord(text: "دلفين", vowelled: "دُلفين", emoji: "🐬",
                  hint: "حيوان بحري ذكي يقفز فوق الموج", category: .animal),
        GamesWord(text: "زرافة", vowelled: "زَرافة", emoji: "🦒",
                  hint: "حيوان رقبته طويلة جدًّا", category: .animal),
        GamesWord(text: "نحلة", vowelled: "نَحلة", emoji: "🐝",
                  hint: "حشرة تصنع العسل", category: .animal),
        GamesWord(text: "فراشة", vowelled: "فَراشة", emoji: "🦋",
                  hint: "حشرة ملوّنة الجناحين", category: .animal),
        GamesWord(text: "أرنب", vowelled: "أَرنَب", emoji: "🐰",
                  hint: "حيوان أذناه طويلتان ويقفز", category: .animal),
    ]

    static let places: [GamesWord] = [
        GamesWord(text: "بيت", vowelled: "بَيت", emoji: "🏠",
                  hint: "المكان الذي نسكن فيه", category: .place),
        GamesWord(text: "ملعب", vowelled: "مَلعَب", emoji: "⚽",
                  hint: "مكان واسع نلعب فيه الكرة", category: .place),
        GamesWord(text: "مسجد", vowelled: "مَسجِد", emoji: "🕌",
                  hint: "مكان نصلّي فيه", category: .place),
        GamesWord(text: "مطبخ", vowelled: "مَطبَخ", emoji: "🍳",
                  hint: "غرفة نطبخ فيها الطعام", category: .place),
        GamesWord(text: "مدرسة", vowelled: "مَدرَسة", emoji: "🏫",
                  hint: "مكان نتعلّم فيه مع المعلّم", category: .place),
        GamesWord(text: "مكتبة", vowelled: "مَكتَبة", emoji: "📚",
                  hint: "مكان مليء بالكتب", category: .place),
        GamesWord(text: "حديقة", vowelled: "حَديقة", emoji: "🌳",
                  hint: "مكان فيه أشجار وزهور نلعب فيه", category: .place),
        GamesWord(text: "بستان", vowelled: "بُستان", emoji: "🌷",
                  hint: "أرض مزروعة بالأشجار والورد", category: .place),
    ]

    static let objects: [GamesWord] = [
        GamesWord(text: "قلم", vowelled: "قَلَم", emoji: "✏️",
                  hint: "أداة نكتب بها", category: .object),
        GamesWord(text: "كتاب", vowelled: "كِتاب", emoji: "📖",
                  hint: "شيء نقرأ فيه ونتعلّم منه", category: .object),
        GamesWord(text: "كرسي", vowelled: "كُرسي", emoji: "🪑",
                  hint: "شيء نجلس عليه", category: .object),
        GamesWord(text: "سرير", vowelled: "سَرير", emoji: "🛏️",
                  hint: "مكان ننام عليه", category: .object),
        GamesWord(text: "مفتاح", vowelled: "مِفتاح", emoji: "🔑",
                  hint: "به نفتح الباب", category: .object),
        GamesWord(text: "مصباح", vowelled: "مِصباح", emoji: "💡",
                  hint: "يضيء الغرفة في الليل", category: .object),
        GamesWord(text: "صندوق", vowelled: "صُندوق", emoji: "📦",
                  hint: "نضع فيه الأشياء ونغلقه", category: .object),
        GamesWord(text: "ساعة", vowelled: "ساعة", emoji: "⏰",
                  hint: "تخبرنا كم الوقت", category: .object),
        GamesWord(text: "مظلة", vowelled: "مِظَلّة", emoji: "☂️",
                  hint: "تحمينا من المطر", category: .object),
        GamesWord(text: "باب", vowelled: "باب", emoji: "🚪",
                  hint: "ندخل منه إلى الغرفة", category: .object),
        GamesWord(text: "نافذة", vowelled: "نافِذة", emoji: "🪟",
                  hint: "نرى منها ما في الخارج", category: .object),
        GamesWord(text: "ملعقة", vowelled: "مِلعَقة", emoji: "🥄",
                  hint: "نأكل بها الشوربة", category: .object),
    ]

    static let food: [GamesWord] = [
        GamesWord(text: "خبز", vowelled: "خُبز", emoji: "🍞",
                  hint: "نأكله مع كل وجبة تقريبًا", category: .food),
        GamesWord(text: "لبن", vowelled: "لَبَن", emoji: "🥛",
                  hint: "شراب أبيض من البقرة", category: .food),
        GamesWord(text: "عسل", vowelled: "عَسَل", emoji: "🍯",
                  hint: "حلو وتصنعه النحلة", category: .food),
        GamesWord(text: "جبن", vowelled: "جُبن", emoji: "🧀",
                  hint: "يُصنع من الحليب ونضعه في الشطيرة", category: .food),
        GamesWord(text: "بيض", vowelled: "بَيض", emoji: "🥚",
                  hint: "تضعه الدجاجة ونقليه للفطور", category: .food),
        GamesWord(text: "سكر", vowelled: "سُكَّر", emoji: "🍬",
                  hint: "يجعل الطعام حلو المذاق", category: .food),
        GamesWord(text: "ملح", vowelled: "مِلح", emoji: "🧂",
                  hint: "أبيض ويجعل الطعام مالحًا", category: .food),
        GamesWord(text: "عصير", vowelled: "عَصير", emoji: "🧃",
                  hint: "شراب نعصره من الفاكهة", category: .food),
        GamesWord(text: "حليب", vowelled: "حَليب", emoji: "🥛",
                  hint: "يقوّي العظام ولونه أبيض", category: .food),
        GamesWord(text: "قهوة", vowelled: "قَهوة", emoji: "☕",
                  hint: "شراب ساخن يحبّه الكبار", category: .food),
    ]

    static let nature: [GamesWord] = [
        GamesWord(text: "شمس", vowelled: "شَمس", emoji: "☀️",
                  hint: "تضيء النهار وتدفئنا", category: .nature),
        GamesWord(text: "قمر", vowelled: "قَمَر", emoji: "🌙",
                  hint: "يضيء في السماء ليلًا", category: .nature),
        GamesWord(text: "نجم", vowelled: "نَجم", emoji: "⭐",
                  hint: "نقطة لامعة في سماء الليل", category: .nature),
        GamesWord(text: "بحر", vowelled: "بَحر", emoji: "🌊",
                  hint: "ماء كثير مالح فيه سمك", category: .nature),
        GamesWord(text: "جبل", vowelled: "جَبَل", emoji: "⛰️",
                  hint: "مرتفع عالٍ من الصخر", category: .nature),
        GamesWord(text: "نهر", vowelled: "نَهر", emoji: "🏞️",
                  hint: "ماء عذب يجري بين الأرض", category: .nature),
        GamesWord(text: "مطر", vowelled: "مَطَر", emoji: "🌧️",
                  hint: "ماء ينزل من السحاب", category: .nature),
        GamesWord(text: "ثلج", vowelled: "ثَلج", emoji: "❄️",
                  hint: "أبيض بارد ينزل في الشتاء", category: .nature),
        GamesWord(text: "سحاب", vowelled: "سَحاب", emoji: "☁️",
                  hint: "يسبح في السماء ويحمل المطر", category: .nature),
        GamesWord(text: "ورد", vowelled: "وَرد", emoji: "🌹",
                  hint: "نبات جميل الرائحة نهديه", category: .nature),
        GamesWord(text: "شجرة", vowelled: "شَجَرة", emoji: "🌳",
                  hint: "لها جذع وأغصان وظل", category: .nature),
        GamesWord(text: "ريح", vowelled: "ريح", emoji: "💨",
                  hint: "هواء متحرّك يحرّك الأغصان", category: .nature),
    ]

    static let clothing: [GamesWord] = [
        GamesWord(text: "قميص", vowelled: "قَميص", emoji: "👕",
                  hint: "نلبسه على الصدر وله أكمام", category: .clothing),
        GamesWord(text: "فستان", vowelled: "فُستان", emoji: "👗",
                  hint: "لباس طويل جميل", category: .clothing),
        GamesWord(text: "حذاء", vowelled: "حِذاء", emoji: "👟",
                  hint: "نلبسه في القدمين", category: .clothing),
        GamesWord(text: "قبعة", vowelled: "قُبّعة", emoji: "🧢",
                  hint: "نضعها على الرأس", category: .clothing),
        GamesWord(text: "جوارب", vowelled: "جَوارِب", emoji: "🧦",
                  hint: "نلبسها قبل الحذاء", category: .clothing),
    ]

    static let transport: [GamesWord] = [
        GamesWord(text: "قطار", vowelled: "قِطار", emoji: "🚆",
                  hint: "طويل ويمشي على قضبان", category: .transport),
        GamesWord(text: "سيارة", vowelled: "سَيّارة", emoji: "🚗",
                  hint: "لها أربع عجلات ونركبها", category: .transport),
        GamesWord(text: "دراجة", vowelled: "دَرّاجة", emoji: "🚲",
                  hint: "لها عجلتان ونركبها بالدوّاسة", category: .transport),
        GamesWord(text: "طائرة", vowelled: "طائِرة", emoji: "✈️",
                  hint: "تطير بنا فوق السحاب", category: .transport),
        GamesWord(text: "سفينة", vowelled: "سَفينة", emoji: "🚢",
                  hint: "تحملنا فوق البحر", category: .transport),
        GamesWord(text: "قارب", vowelled: "قارِب", emoji: "⛵",
                  hint: "مركب صغير في الماء", category: .transport),
    ]

    // MARK: - Queries

    /// Words of an exact letter count that كلمتي can build a keyboard round from.
    static func spellable(length: Int) -> [GamesWord] {
        all.filter { $0.letterCount == length && $0.isKeyboardSpellable }
    }

    /// Words within a letter-count range, for the games that lay out real tiles.
    static func words(lengthIn range: ClosedRange<Int>) -> [GamesWord] {
        all.filter { range.contains($0.letterCount) }
    }

    /// A word's record, if the bank has one.
    static func word(_ text: String) -> GamesWord? {
        all.first { $0.text == text }
    }
}
