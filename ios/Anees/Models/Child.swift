import Foundation

/// A child profile under a parent account.
///
/// Progress figures live here rather than in a separate type because every screen
/// that shows a child shows at least one of them — the home streak, the profile
/// header, the parent dashboard. Splitting them would mean two fetches for one row.
struct Child: Codable, Identifiable, Equatable, Sendable {
    let id: String
    /// The number shown beside the child's name. Assigned by the database when
    /// the child is created; never changes and is never given to another child.
    /// `nil` only for a profile loaded from a database that predates it.
    var number: Int?
    let parentId: String
    var name: String
    var age: Int
    var avatar: Avatar
    var level: LearningLevel
    var points: Int
    var streakDays: Int
    var levelProgress: Double
    var createdAt: Date

    init(
        id: String,
        number: Int? = nil,
        parentId: String,
        name: String,
        age: Int,
        avatar: Avatar,
        level: LearningLevel,
        points: Int = 0,
        streakDays: Int = 0,
        levelProgress: Double = 0,
        createdAt: Date = .now
    ) {
        self.id = id
        self.number = number
        self.parentId = parentId
        self.name = name
        self.age = age
        self.avatar = avatar
        self.level = level
        self.points = points
        self.streakDays = streakDays
        self.levelProgress = min(max(levelProgress, 0), 1)
        self.createdAt = createdAt
    }

    /// "8 سنوات · المستوى الأول" — the subtitle used in profile headers.
    ///
    /// `arabicYears` rather than a fixed "سنوات": an eleven-year-old, inside
    /// this app's own 6–11 audience, was shown "11 سنوات" instead of "11 سنة".
    var summary: String {
        "\(age.arabicYears) · \(level.title)"
    }
}

/// The fields a parent fills in when creating a profile. Keeps `Child`'s
/// server-owned fields (id, points, streak) out of the creation call.
struct NewChildDraft: Equatable, Sendable {
    var name: String = ""
    var age: Int = 7
    var avatar: Avatar = .owl
    var level: LearningLevel = .beginner

    /// Ages Anees is designed for. The AI prompts across the existing Python
    /// services are tuned for 6–11 (see `AneesWordGame(age_range:)`), so the
    /// picker does not offer ages the content was not written for.
    static let ageRange = 6...11
}
