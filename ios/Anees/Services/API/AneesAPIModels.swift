import Foundation

/// Response shapes from the Anees backend.
///
/// These mirror the FastAPI Pydantic models. `JSONDecoder.api` converts
/// snake_case, so the property names stay Swift-idiomatic without per-field
/// `CodingKeys`.
///
/// Note what is *absent* from every question type: the correct answer. The
/// backend deliberately withholds it until the child commits, and modelling it
/// as optional here would invite a future change that started sending it.

// MARK: - Health

struct HealthResponse: Decodable, Sendable {
    let status: String
    let service: String
}

// MARK: - مصحح الكتابة

struct WritingError: Decodable, Sendable, Identifiable {
    let word: String
    let correction: String
    let explanation: String

    var id: String { "\(word)→\(correction)" }
}

/// Feedback and errors, which is all `spell_checker.py` returns.
struct WritingCheck: Decodable, Sendable {
    let originalText: String
    let errors: [WritingError]
    let feedback: String
}

// MARK: - رفيق القراءة

struct VocabularyItem: Decodable, Sendable, Identifiable {
    let word: String
    let meaning: String

    var id: String { word }
}

struct ReadingPassage: Decodable, Sendable {
    let storyId: String
    let title: String?
    let content: String
    let vocabulary: [VocabularyItem]
    let level: String
}

struct ReadingQuestion: Decodable, Sendable, Identifiable {
    let id: String
    let question: String
    let options: [String]
}

struct ReadingQuestions: Decodable, Sendable {
    let storyId: String
    let questions: [ReadingQuestion]
}

struct ReadingAnswer: Encodable, Sendable {
    let questionId: String
    let selected: String
}

struct ReadingCompleteBody: Encodable, Sendable {
    let childId: String
    let storyId: String
    let answers: [ReadingAnswer]
    let durationSeconds: Int?
}

struct AnswerReview: Decodable, Sendable, Identifiable {
    let questionId: String
    let question: String
    let selected: String
    let correctAnswer: String
    let isCorrect: Bool

    var id: String { questionId }
}

struct ReadingResult: Decodable, Sendable {
    let score: Int
    let questionsTotal: Int
    let questionsCorrect: Int
    let feedback: String
    let review: [AnswerReview]
}

// MARK: - اصنع قصتك

struct Story: Decodable, Sendable, Identifiable {
    let id: String
    let title: String?
    let content: String
    let topic: String?
    let character: String?
    let level: String
    let vocabulary: [VocabularyItem]
    let isFavorite: Bool
    let createdAt: Date?

    var displayTitle: String {
        title?.isEmpty == false ? title! : "قصة بلا عنوان"
    }

    /// Memberwise init so the client can build a modified copy for an
    /// optimistic update. Declaring one on a `Decodable` struct suppresses the
    /// synthesised memberwise initialiser, so it has to be written out.
    init(
        id: String, title: String?, content: String, topic: String?,
        character: String?, level: String, vocabulary: [VocabularyItem],
        isFavorite: Bool, createdAt: Date?
    ) {
        self.id = id
        self.title = title
        self.content = content
        self.topic = topic
        self.character = character
        self.level = level
        self.vocabulary = vocabulary
        self.isFavorite = isFavorite
        self.createdAt = createdAt
    }
}

// MARK: - لعبة الكلمات

struct GameStartBody: Encodable, Sendable {
    let childId: String
    let questionCount: Int
}

struct GameQuestion: Decodable, Sendable, Identifiable {
    let id: String
    let question: String
    let options: [String]
}

struct GameSession: Decodable, Sendable {
    let sessionId: String
    let questions: [GameQuestion]
}

struct GameAnswer: Decodable, Sendable {
    let isCorrect: Bool
    let correctAnswer: String
    let explanation: String
    let pointsAwarded: Int
}

/// Time an activity was on screen. `activity` is the module's raw value, which
/// is also the server's `activity_kind`.
struct TimeSpentBody: Encodable, Sendable {
    let childId: String
    let activity: String
    let seconds: Int
}

struct GameCompleteBody: Encodable, Sendable {
    let sessionId: String
    let durationSeconds: Int?
}

/// `score` is points (ten per correct answer); `accuracy` is a percentage.
struct GameSummary: Decodable, Sendable {
    let sessionId: String
    let questionsTotal: Int
    let questionsCorrect: Int
    let score: Int
    let accuracy: Int
    let feedback: String
    let achievementsUnlocked: [String]
}

// MARK: - محسن النطق

struct LetterReference: Decodable, Sendable {
    let letter: String
    /// "recording" when a curated clip exists, "device_tts" otherwise.
    let source: String
    let audioUrl: String?
    /// Vowelled text for the client to speak when `source` is "device_tts", so
    /// the synthesiser says the letter's sound rather than its alphabet name.
    let speechText: String?

    var usesDeviceSpeech: Bool { source == "device_tts" }
}

struct PronunciationResult: Decodable, Sendable {
    let targetLetter: String
    let predictedLetter: String?
    let score: Int
    let isCorrect: Bool
    let message: String
    let hint: String
}

// MARK: - مقيم الخط

struct HandwritingResult: Decodable, Sendable {
    let targetLetter: String
    let predictedLetter: String
    let score: Int
    let grade: String
    let message: String
    let hint: String
    let alternatives: [String]
}


// MARK: - إنجازاتي

struct Achievement: Decodable, Sendable, Identifiable {
    let code: String
    let title: String
    let description: String
    let icon: String
    let points: Int
    let earned: Bool
    let earnedAt: Date?
    /// 0...1 toward the criterion, so a locked badge can show how close it is
    /// rather than only that it is locked.
    let progress: Double

    var id: String { code }
}


// MARK: - لوحة الأهل

struct ModuleProgress: Decodable, Sendable {
    let attempts: Int
    let averageScore: Int
}

struct DailyActivity: Decodable, Sendable, Identifiable {
    let day: String
    /// Saturday-first Arabic weekday label, computed server-side so the chart
    /// and its axis cannot disagree about which column is which day.
    let label: String
    let activities: Int
    let minutes: Int
    /// What the app timed. Absent from a backend older than the dashboard, in
    /// which case `minutes` is all there is.
    let seconds: Int?

    var id: String { day }

    /// The child finished at least one activity that day. Time alone does not
    /// count: opening an activity and closing it is not a day of practice.
    var isActive: Bool { activities > 0 }
}

struct ErrorExample: Decodable, Sendable, Identifiable {
    let wrong: String
    let correct: String

    var id: String { "\(wrong)→\(correct)" }
}

struct CommonError: Decodable, Sendable, Identifiable {
    let category: String
    let title: String
    /// What a parent can do about it. A count alone is a report card.
    let hint: String
    let occurrences: Int
    let examples: [ErrorExample]

    var id: String { category }
}

struct ChildProgress: Decodable, Sendable {
    let childId: String
    let childNumber: Int?
    let name: String
    let age: Int
    let level: String
    let points: Int
    let streakDays: Int
    let levelProgress: Double

    let writing: ModuleProgress
    let pronunciation: ModuleProgress
    let handwriting: ModuleProgress
    let reading: ModuleProgress
    let gamesPlayed: Int
    let bestGameAccuracy: Int
    let storiesCreated: Int

    let weeklyActivity: [DailyActivity]
    let commonErrors: [CommonError]
    let achievementsEarned: Int
    let totalMinutes: Int
    /// Dashboard sections the family's plan does not include
    /// (dashboard_ai_summary, dashboard_advanced, weekly_report). The server
    /// withholds their data; the screen draws them locked.
    var lockedFeatures: [String]? = nil

    func isLocked(_ feature: String) -> Bool {
        lockedFeatures?.contains(feature) ?? false
    }
}


// MARK: - لوحة التقدم

/// The strengths-and-practice summary, for one child.
struct ChildInsights: Decodable, Sendable, Equatable {
    enum Status: String, Decodable, Sendable {
        case ready
        /// Too little activity for a summary to mean anything.
        case notEnough = "not_enough"
        /// Enough activity, but no summary could be written right now.
        case unavailable
    }

    let status: Status
    /// Written to the child.
    let strengths: [String]
    let practice: [String]
    /// Written to the parent. Shown only behind the parent gate.
    let parentSummary: String?
    let parentTips: [String]
    let gradedAttempts: Int
    let attemptsNeeded: Int
}

struct TimeSpentReceipt: Decodable, Sendable {
    let recordedSeconds: Int
}
