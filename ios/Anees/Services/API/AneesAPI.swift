import Foundation

/// Client for the Anees backend.
///
/// Every AI-backed feature goes through here. The iOS app talks to Supabase
/// directly for authentication and child profiles — GoTrue and RLS already do
/// those correctly — but never for anything involving a model. That boundary is
/// the build spec's hard rule, and it is what keeps provider keys on the server.
///
/// The access token comes from the live session rather than being captured at
/// construction, so a refreshed token is picked up without rebuilding the client.
actor AneesAPI {

    // Internal rather than private: the transport extension lives in
    // AneesAPITransport.swift, and Swift's `private` is file-scoped.
    let baseURL: URL
    let session: URLSession
    let tokenProvider: @Sendable () async -> String?

    /// Called when the backend rejects the token.
    ///
    /// Handled here rather than in each screen because *every* request goes
    /// through this actor. Six screens each remembering to sign out on a 401
    /// is six chances to forget, and the one that forgets leaves a child
    /// tapping a retry button that can never succeed.
    let onUnauthorized: @Sendable () async -> Void

    init(
        baseURL: URL = AppConfig.apiBaseURL,
        session: URLSession = .shared,
        tokenProvider: @escaping @Sendable () async -> String?,
        onUnauthorized: @escaping @Sendable () async -> Void = {}
    ) {
        self.baseURL = baseURL
        self.session = session
        self.tokenProvider = tokenProvider
        self.onUnauthorized = onUnauthorized
    }

    // MARK: - Health

    func health() async throws -> HealthResponse {
        try await get("health", authenticated: false)
    }

    // MARK: - مصحح الكتابة

    func checkWriting(childId: String, text: String, idempotencyKey: String? = nil) async throws -> WritingCheck {
        try await post("writing/check", body: [
            "child_id": childId,
            "text": text,
        ], idempotencyKey: idempotencyKey)
    }

    // MARK: - رفيق القراءة

    func generatePassage(
        childId: String, topic: String? = nil, level: String? = nil, idempotencyKey: String? = nil
    ) async throws -> ReadingPassage {
        var body: [String: String] = ["child_id": childId]
        body["topic"] = topic
        body["level"] = level
        return try await post("reading/generate", body: body, idempotencyKey: idempotencyKey)
    }

    func readingQuestions(childId: String, storyId: String, idempotencyKey: String? = nil) async throws -> ReadingQuestions {
        try await post("reading/questions", body: [
            "child_id": childId,
            "story_id": storyId,
        ], idempotencyKey: idempotencyKey)
    }

    func completeReading(
        childId: String, storyId: String, answers: [ReadingAnswer], durationSeconds: Int?
    ) async throws -> ReadingResult {
        try await post("reading/complete", body: ReadingCompleteBody(
            childId: childId, storyId: storyId,
            answers: answers, durationSeconds: durationSeconds
        ))
    }

    // MARK: - اصنع قصتك

    func storyTopics() async throws -> [String] { try await get("stories/topics") }
    func storyCharacters() async throws -> [String] { try await get("stories/characters") }

    func createStory(
        childId: String, topic: String, character: String, level: String? = nil,
        idempotencyKey: String? = nil
    ) async throws -> Story {
        var body: [String: String] = [
            "child_id": childId, "topic": topic, "character": character,
        ]
        body["level"] = level
        return try await post("stories", body: body, idempotencyKey: idempotencyKey)
    }

    func library(childId: String, favoritesOnly: Bool = false) async throws -> [Story] {
        try await get("stories", query: [
            URLQueryItem(name: "child_id", value: childId),
            URLQueryItem(name: "favorites_only", value: favoritesOnly ? "true" : "false"),
        ])
    }

    func toggleFavorite(childId: String, storyId: String) async throws -> Story {
        try await post(
            "stories/\(storyId)/favorite",
            query: [URLQueryItem(name: "child_id", value: childId)],
            body: EmptyBody()
        )
    }

    // MARK: - لعبة الكلمات

    func startGame(childId: String, questionCount: Int = 10, idempotencyKey: String? = nil) async throws -> GameSession {
        try await post("game/start", body: GameStartBody(
            childId: childId, questionCount: questionCount
        ), idempotencyKey: idempotencyKey)
    }

    func answerGame(
        sessionId: String, questionId: String, selected: String
    ) async throws -> GameAnswer {
        try await post("game/answer", body: [
            "session_id": sessionId,
            "question_id": questionId,
            "selected": selected,
        ])
    }

    func completeGame(sessionId: String, durationSeconds: Int?) async throws -> GameSummary {
        try await post("game/complete", body: GameCompleteBody(
            sessionId: sessionId, durationSeconds: durationSeconds
        ))
    }

    // MARK: - محسن النطق

    func pronunciationLetters() async throws -> [String] {
        try await get("pronunciation/letters")
    }

    func pronunciationReference(letter: String) async throws -> LetterReference {
        let encoded = letter.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed
        ) ?? letter
        return try await get("pronunciation/reference/\(encoded)")
    }

    func evaluatePronunciation(
        childId: String, targetLetter: String, wav: Data, idempotencyKey: String? = nil
    ) async throws -> PronunciationResult {
        try await upload(
            "pronunciation/evaluate",
            fields: ["child_id": childId, "target_letter": targetLetter],
            fileField: "audio", filename: "recording.wav",
            mimeType: "audio/wav", data: wav, idempotencyKey: idempotencyKey
        )
    }

    // MARK: - لوحة الأهل

    func childProgress(childId: String) async throws -> ChildProgress {
        try await get("progress/child/\(childId)")
    }

    // MARK: - لوحة التقدم

    func childInsights(childId: String) async throws -> ChildInsights {
        try await get("progress/insights", query: [
            URLQueryItem(name: "child_id", value: childId),
        ])
    }

    /// Reports how long an activity was on screen. Time only — points and the
    /// streak are recorded by the server when an activity is graded.
    @discardableResult
    func recordTime(
        childId: String, activity: String, seconds: Int
    ) async throws -> TimeSpentReceipt {
        try await post("progress/time", body: TimeSpentBody(
            childId: childId, activity: activity, seconds: seconds
        ))
    }

    // MARK: - إنجازاتي

    func achievements(childId: String) async throws -> [Achievement] {
        try await get("progress/achievements", query: [
            URLQueryItem(name: "child_id", value: childId),
        ])
    }

    // MARK: - مقيم الخط

    func handwritingLetters() async throws -> [String] {
        try await get("handwriting/letters")
    }

    func evaluateHandwriting(
        childId: String, targetLetter: String, jpeg: Data, idempotencyKey: String? = nil
    ) async throws -> HandwritingResult {
        try await upload(
            "handwriting/evaluate",
            fields: ["child_id": childId, "target_letter": targetLetter],
            fileField: "image", filename: "letter.jpg",
            mimeType: "image/jpeg", data: jpeg, idempotencyKey: idempotencyKey
        )
    }
}
