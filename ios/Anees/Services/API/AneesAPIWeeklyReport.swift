import Foundation

extension AneesAPI {
    /// تقرير الأسبوع — Plus and Family. The server answers 403 feature_locked
    /// on the free plan; the dashboard does not ask then.
    func weeklyReport(childId: String) async throws -> WeeklyReport {
        try await get("progress/weekly-report", query: [
            URLQueryItem(name: "child_id", value: childId),
        ])
    }
}

/// The last seven days against the seven before, from the figures alone.
struct WeeklyReport: Decodable, Sendable, Equatable {
    /// "2026-11-12" — a day, as `DailyActivity.day` is.
    let start: String
    let end: String
    let minutes: Int
    let previousMinutes: Int
    let activeDays: Int
    let previousActiveDays: Int
    let activities: Int
    let previousActivities: Int
    let points: Int
    let modules: [ModuleWeek]
    let mostPractised: String?
    let strongest: String?
    let needsPractice: String?
}

struct ModuleWeek: Decodable, Sendable, Equatable, Identifiable {
    let module: String
    let attempts: Int
    let previousAttempts: Int
    let averageScore: Int?
    let previousAverageScore: Int?

    var id: String { module }
}
