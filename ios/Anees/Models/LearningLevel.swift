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
        case .beginner: return "٦ - ٧ سنوات"
        case .intermediate: return "٨ - ٩ سنوات"
        case .advanced: return "١٠ - ١١ سنة"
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
