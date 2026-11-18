import XCTest
@testable import Anees

/// One Idempotency-Key per user action — and the retry after a lost response
/// carrying it, so the server answers with the first result instead of
/// charging twice. (The server side of the same retry is in
/// backend/tests/test_billing.py.)
final class ActionKeyTests: XCTestCase {

    func testTheSameActionRetriedAfterNoAnswerKeepsItsKey() {
        let action = ActionKey()
        let first = action.key(for: "جملتي")
        action.record(APIError.offline)
        XCTAssertEqual(action.key(for: "جملتي"), first)
        action.record(APIError.timedOut)
        XCTAssertEqual(action.key(for: "جملتي"), first)
    }

    func testStillRunningOnTheServerKeepsTheKey() {
        let action = ActionKey()
        let first = action.key(for: "a")
        action.record(APIError.server(status: 409, code: "request_in_progress", message: nil))
        XCTAssertEqual(action.key(for: "a"), first)
    }

    func testAnyAnswerFromTheServerEndsTheAction() {
        for error in [
            APIError.server(status: 503, code: "ai_unavailable", message: nil),
            APIError.server(status: 402, code: "insufficient_credits", message: nil),
            APIError.server(status: 409, code: "idempotency_key_reused", message: nil),
        ] {
            let action = ActionKey()
            let first = action.key(for: "a")
            action.record(error)
            XCTAssertNotEqual(action.key(for: "a"), first, "\(error): refunded on the server, so a new key")
        }
        let action = ActionKey()
        let first = action.key(for: "a")
        action.record(nil)
        XCTAssertNotEqual(action.key(for: "a"), first, "after success, doing it again is a new action")
    }

    func testDifferentInputIsADifferentAction() {
        let action = ActionKey()
        let first = action.key(for: "جملة")
        action.record(APIError.offline)
        XCTAssertNotEqual(action.key(for: "جملة أخرى"), first)
    }

    func testRecordingsAreTellApartByContent() {
        XCTAssertEqual(Data([1, 2, 3]).actionFingerprint, Data([1, 2, 3]).actionFingerprint)
        XCTAssertNotEqual(Data([1, 2, 3]).actionFingerprint, Data([1, 2, 4]).actionFingerprint)
    }
}

// MARK: - Through the real client

/// Plays the server: answers each request with the next scripted response
/// and records the Idempotency-Key it was sent.
final class ScriptedServer: URLProtocol {
    enum Reply { case lost, json(Int, String) }

    nonisolated(unsafe) static var replies: [Reply] = []
    nonisolated(unsafe) static var keys: [String?] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.keys.append(request.value(forHTTPHeaderField: "Idempotency-Key"))
        let reply = Self.replies.isEmpty ? .lost : Self.replies.removeFirst()
        switch reply {
        case .lost:
            // The server did the work; the answer never arrived.
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
        case .json(let status, let body):
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

@MainActor
final class RetryAfterLostResponseTests: XCTestCase {

    private static let checked = #"{"original_text":"ذهبت الى المدرسة","errors":[],"feedback":"أحسنت"}"#

    private func model() -> WritingViewModel {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScriptedServer.self]
        let api = AneesAPI(
            baseURL: URL(string: "https://anees.test")!,
            session: URLSession(configuration: configuration),
            tokenProvider: { "token" }
        )
        let model = WritingViewModel(api: api, childId: "c1")
        model.text = "ذهبت الى المدرسة"
        return model
    }

    override func setUp() {
        ScriptedServer.replies = []
        ScriptedServer.keys = []
    }

    func testARetryAfterALostResponseCarriesTheSameKey() async {
        ScriptedServer.replies = [.lost, .json(200, Self.checked)]
        let model = model()

        await model.check()
        XCTAssertNotNil(model.state.failure, "the response was lost")
        model.editAgain()
        await model.check()

        XCTAssertNotNil(model.state.value, "the retry got the result")
        XCTAssertEqual(ScriptedServer.keys.count, 2)
        XCTAssertNotNil(ScriptedServer.keys[0])
        XCTAssertEqual(ScriptedServer.keys[0], ScriptedServer.keys[1],
                       "same key, so the server returns the stored result and charges once")
    }

    func testAfterAnAnswerTheNextCheckIsANewAction() async {
        ScriptedServer.replies = [.json(200, Self.checked), .json(200, Self.checked)]
        let model = model()

        await model.check()
        model.editAgain()
        await model.check()

        XCTAssertNotEqual(ScriptedServer.keys[0], ScriptedServer.keys[1])
    }

    func testAfterAServerErrorTheRetryIsANewKey() async {
        let failed = #"{"code":"ai_unavailable","message":"أنيس مشغول قليلًا"}"#
        ScriptedServer.replies = [.json(503, failed), .json(200, Self.checked)]
        let model = model()

        await model.check()
        await model.check()

        XCTAssertNotEqual(ScriptedServer.keys[0], ScriptedServer.keys[1],
                          "the server answered and refunded it; the same key would be refused as reused")
    }

    func testABlockReachesTheChildAsParentHelpNotCredits() async {
        let refused = #"{"code":"insufficient_credits","message":"x","details":{"cost":2,"balance":0}}"#
        ScriptedServer.replies = [.json(402, refused)]
        let model = model()

        await model.check()

        let failure = model.state.failure
        XCTAssertEqual(failure?.block, .needsParent)
        XCTAssertEqual(failure?.message, "أنيس يحتاج مساعدة وليّ أمرك")
        XCTAssertEqual(failure?.canRetry, false)
    }
}
