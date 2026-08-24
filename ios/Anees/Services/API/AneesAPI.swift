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

    init(
        baseURL: URL = AppConfig.apiBaseURL,
        session: URLSession = .shared,
        tokenProvider: @escaping @Sendable () async -> String?
    ) {
        self.baseURL = baseURL
        self.session = session
        self.tokenProvider = tokenProvider
    }

    // MARK: - Health

    func health() async throws -> HealthResponse {
        try await get("health", authenticated: false)
    }

    // MARK: - مصحح الكتابة

    func checkWriting(childId: String, text: String) async throws -> WritingCheck {
        try await post("writing/check", body: [
            "child_id": childId,
            "text": text,
        ])
    }

    // MARK: - رفيق القراءة

    func generatePassage(
        childId: String, topic: String? = nil, level: String? = nil
    ) async throws -> ReadingPassage {
        var body: [String: String] = ["child_id": childId]
        body["topic"] = topic
        body["level"] = level
        return try await post("reading/generate", body: body)
    }

    func readingQuestions(childId: String, storyId: String) async throws -> ReadingQuestions {
        try await post("reading/questions", body: [
            "child_id": childId,
            "story_id": storyId,
        ])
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
        childId: String, topic: String, character: String, level: String? = nil
    ) async throws -> Story {
        var body: [String: String] = [
            "child_id": childId, "topic": topic, "character": character,
        ]
        body["level"] = level
        return try await post("stories", body: body)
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

    func startGame(childId: String, questionCount: Int = 10) async throws -> GameSession {
        try await post("game/start", body: GameStartBody(
            childId: childId, questionCount: questionCount
        ))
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
        childId: String, targetLetter: String, wav: Data
    ) async throws -> PronunciationResult {
        try await upload(
            "pronunciation/evaluate",
            fields: ["child_id": childId, "target_letter": targetLetter],
            fileField: "audio", filename: "recording.wav",
            mimeType: "audio/wav", data: wav
        )
    }

    // MARK: - لوحة الأهل

    func childProgress(childId: String) async throws -> ChildProgress {
        try await get("progress/child/\(childId)")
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
        childId: String, targetLetter: String, jpeg: Data
    ) async throws -> HandwritingResult {
        try await upload(
            "handwriting/evaluate",
            fields: ["child_id": childId, "target_letter": targetLetter],
            fileField: "image", filename: "letter.jpg",
            mimeType: "image/jpeg", data: jpeg
        )
    }
}
