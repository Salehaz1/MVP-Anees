import SwiftUI

/// A child's reading level. Drives story difficulty, vocabulary, and sentence
/// length across رفيق القراءة, اصنع قصتك, and لعبة الكلمات.
///
/// Persisted by `rawValue`, so these strings are storage keys — renaming one is a
/// migration, not a refactor.
enum LearningLevel: String, CaseIterable, Codable, Identifiable, Sendable {
    case beginner
    case intermediate
    case advanced

    var id: String { rawValue }

    var title: String {
        switch self {
        case .beginner: return "مبتدئ"
        case .intermediate: return "متوسط"
        case .advanced: return "متقدم"
        }
    }

    var summary: String {
        switch self {
        case .beginner: return "كلمات بسيطة وجمل قصيرة"
        case .intermediate: return "جمل أطول ومفردات أوسع"
        case .advanced: return "فقرات كاملة ومفردات غنية"
        }
    }

    /// Rough age guidance shown beside each option. Guidance only — a parent can
    /// pick any level for any child.
    var ageHint: String {
        switch self {
        // Latin digits, like every other number in the app. These were the one
        // place still writing Eastern Arabic-Indic ones, which `AppLocale`
        // deliberately pins away from and the logic probe asserts against.
        case .beginner: return "6 - 7 سنوات"
        case .intermediate: return "8 - 9 سنوات"
        case .advanced: return "10 - 11 سنة"
        }
    }

    var icon: String {
        switch self {
        case .beginner: return "leaf.fill"
        case .intermediate: return "flame.fill"
        case .advanced: return "star.fill"
        }
    }

    var accent: Color {
        switch self {
        case .beginner: return AppColors.success
        case .intermediate: return AppColors.amber
        case .advanced: return AppColors.coral
        }
    }
}
