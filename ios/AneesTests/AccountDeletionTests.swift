import XCTest
@testable import Anees

// MARK: - The flow

/// حذف الحساب: what the screen allows, what each server answer becomes, and
/// that nothing local is cleared until the server says the account is gone.
@MainActor
final class AccountDeletionFlowTests: XCTestCase {

    private var api: FakeAccountAPI!
    private var purged = 0
    private var finished = 0
    private var deviceSubscription = false

    override func setUp() {
        api = FakeAccountAPI()
        purged = 0
        finished = 0
        deviceSubscription = false
    }

    private func model(children: [String] = ["ليان", "يوسف"]) -> DeleteAccountViewModel {
        DeleteAccountViewModel(context: AccountDeletionContext(
            api: api,
            childNames: children,
            deviceHasSubscription: { [unowned self] in deviceSubscription },
            purgeLocalData: { [unowned self] in purged += 1 },
            finish: { [unowned self] in finished += 1 }
        ))
    }

    private func confirmed(_ model: DeleteAccountViewModel, password: String = "secret-1") async {
        await model.load()
        model.acknowledgedSubscription = true
        model.continueToConfirmation()
        model.confirmation = "حذف"
        model.password = password
    }

    // MARK: Step 1

    func testNothingCanContinueBeforeThePreviewLoads() async {
        let model = model()
        XCTAssertFalse(model.canContinue)
        api.previewError = APIError.offline
        await model.load()
        XCTAssertFalse(model.canContinue)
        guard case .failed = model.preview else { return XCTFail("expected the error state") }
    }

    func testWithoutASubscriptionTheParentMayContinue() async {
        let model = model()
        await model.load()
        XCTAssertNil(model.billingWarning)
        XCTAssertTrue(model.canContinue)
        model.continueToConfirmation()
        XCTAssertEqual(model.step, .confirm)
    }

    func testABillingSubscriptionMustBeAcknowledged() async {
        let renews = Date().addingTimeInterval(20 * 86_400)
        api.preview = .init(subscriptionStillBilling: true, plan: "plus", planName: "أنيس بلس",
                            renewsAt: renews, lockedUntil: nil)
        let model = model()
        await model.load()
        XCTAssertEqual(model.billingWarning, .init(planName: "أنيس بلس", renewsAt: renews))
        XCTAssertFalse(model.canContinue)
        model.continueToConfirmation()
        XCTAssertEqual(model.step, .explain)
        model.acknowledgedSubscription = true
        XCTAssertTrue(model.canContinue)
    }

    func testASubscriptionOnlyStoreKitKnowsAboutAlsoWarns() async {
        deviceSubscription = true
        let model = model()
        await model.load()
        XCTAssertEqual(model.billingWarning, .init(planName: nil, renewsAt: nil))
        XCTAssertFalse(model.canContinue)
    }

    // MARK: Step 2

    func testTheTypedWordAndThePasswordAreBothRequired() async {
        let model = model()
        await model.load()
        model.continueToConfirmation()
        XCTAssertFalse(model.canDelete)
        model.confirmation = "حذف"
        XCTAssertFalse(model.canDelete, "no password yet")
        model.password = "secret-1"
        XCTAssertTrue(model.canDelete)
        model.confirmation = "احذف"
        XCTAssertFalse(model.canDelete)
    }

    func testTheWordIsAcceptedWithDiacriticsElongationAndSpaces() {
        for typed in ["حذف", " حذف ", "حَذْف", "حَذْفٌ", "حــذف"] {
            XCTAssertEqual(DeleteAccountViewModel.normalized(typed), "حذف", typed)
        }
        for typed in ["حذ", "حذفت", "delete", "حدف", ""] {
            XCTAssertNotEqual(DeleteAccountViewModel.normalized(typed), "حذف", typed)
        }
        XCTAssertEqual(DeleteAccountViewModel.normalized("أإآٱ"), "اااا")
    }

    func testTheRightPasswordDeletesThenClearsTheDevice() async {
        let model = model()
        await confirmed(model)
        await model.delete()

        XCTAssertEqual(api.passwords, ["secret-1"])
        XCTAssertEqual(model.step, .deleted(stillBilling: false))
        XCTAssertEqual(purged, 1, "local data cleared as soon as the server confirms")
        XCTAssertEqual(finished, 0, "the success screen stays until the parent leaves it")
        XCTAssertEqual(model.password, "")
        model.finish()
        XCTAssertEqual(finished, 1)
    }

    func testTheSuccessScreenRemindsAboutABillingSubscription() async {
        api.result = .init(status: "deleted", subscriptionStillBilling: true)
        let model = model()
        await confirmed(model)
        await model.delete()
        XCTAssertEqual(model.step, .deleted(stillBilling: true))
    }

    func testAWrongPasswordDeletesNothingAndSaysSo() async {
        api.deleteError = APIError.server(status: 403, code: "wrong_password",
                                          message: "كلمة المرور غير صحيحة، ولم يُحذف شيء. بقيت لك 4 محاولات.")
        let model = model()
        await confirmed(model, password: "wrong")
        await model.delete()

        XCTAssertEqual(model.step, .confirm)
        XCTAssertEqual(model.errorMessage, "كلمة المرور غير صحيحة، ولم يُحذف شيء. بقيت لك 4 محاولات.")
        XCTAssertEqual(model.password, "", "the wrong password is cleared")
        XCTAssertEqual(model.confirmation, "حذف", "the typed word stays")
        XCTAssertEqual(purged, 0)
        XCTAssertFalse(model.outcomeUnknown)
    }

    func testTooManyWrongPasswordsLockTheButton() async {
        api.deleteError = APIError.server(status: 429, code: "password_attempts_exceeded",
                                          message: "أُدخلت كلمة مرور غير صحيحة عدة مرات، ولم يُحذف شيء. حاول مرة أخرى بعد 15 دقيقةً.")
        api.lockAfterDelete = Date().addingTimeInterval(900)
        let model = model()
        await confirmed(model, password: "wrong")
        await model.delete()

        XCTAssertTrue(model.isLocked)
        model.password = "secret-1"
        XCTAssertFalse(model.canDelete)
        XCTAssertEqual(purged, 0)
    }

    func testALockFromThePreviewDisablesDeletion() async {
        api.preview = .init(subscriptionStillBilling: false, plan: nil, planName: nil, renewsAt: nil,
                            lockedUntil: Date().addingTimeInterval(600))
        let model = model()
        await confirmed(model)
        XCTAssertTrue(model.isLocked)
        XCTAssertFalse(model.canDelete)
    }

    func testAServerFailureSaysNothingWasDeleted() async {
        api.deleteError = APIError.server(status: 503, code: "account_deletion_failed",
                                          message: "تعذّر حذف الحساب الآن، ولم يُحذف شيء. حاول مرة أخرى بعد قليل.")
        let model = model()
        await confirmed(model)
        await model.delete()
        XCTAssertEqual(model.step, .confirm)
        XCTAssertTrue(model.errorMessage?.contains("لم يُحذف شيء") == true)
        XCTAssertFalse(model.outcomeUnknown)
        XCTAssertEqual(model.password, "secret-1", "kept, so trying again is one tap")
        XCTAssertEqual(purged, 0)
    }

    func testALostAnswerSaysRetryingIsSafeAndTheRetryFinishes() async {
        api.deleteError = APIError.offline
        let model = model()
        await confirmed(model)
        await model.delete()

        XCTAssertTrue(model.outcomeUnknown)
        XCTAssertEqual(model.errorMessage, DeleteAccountViewModel.unknownOutcome)
        XCTAssertEqual(purged, 0, "not cleared before the server confirms")
        XCTAssertTrue(model.canDelete, "the same password, one tap to retry")

        api.deleteError = nil
        await model.delete()
        XCTAssertEqual(model.step, .deleted(stillBilling: false))
        XCTAssertEqual(api.passwords.count, 2)
        XCTAssertEqual(purged, 1)
    }

    func testTheServersUnknownAnswerIsTreatedTheSame() async {
        api.deleteError = APIError.server(status: 503, code: "account_deletion_unknown", message: "x")
        let model = model()
        await confirmed(model)
        await model.delete()
        XCTAssertTrue(model.outcomeUnknown)
    }

    func testDeletingTwiceAtOnceSendsOneRequest() async {
        api.delay = .milliseconds(100)
        let model = model()
        await confirmed(model)
        async let first: Void = model.delete()
        async let second: Void = model.delete()
        _ = await (first, second)
        XCTAssertEqual(api.passwords.count, 1)
    }

    // MARK: Wording

    func testChildrenAreNamed() {
        XCTAssertEqual(DeleteAccountCopy.childrenLine([]), "ملفات الأطفال")
        XCTAssertEqual(DeleteAccountCopy.childrenLine(["ليان"]), "ملف طفلك \("ليان".bidiIsolated)")
        XCTAssertEqual(DeleteAccountCopy.childrenLine(["ليان", "يوسف", "سارة"]),
                       "ملفات أطفالك: \("ليان".bidiIsolated)، \("يوسف".bidiIsolated) و\("سارة".bidiIsolated)")
    }

    func testTheBillingLine() {
        let now = Date()
        let soon = now.addingTimeInterval(86_400)
        XCTAssertEqual(DeleteAccountCopy.billingLine(.init(planName: "أنيس بلس", renewsAt: soon), now: now),
                       "اشتراك أنيس بلس فعّال، ويتجدد تلقائيًا في \(soon.arabicLongDate).")
        XCTAssertEqual(DeleteAccountCopy.billingLine(.init(planName: "أنيس بلس", renewsAt: now.addingTimeInterval(-60)), now: now),
                       "اشتراك أنيس بلس ما زال قائمًا، وتحاول Apple تجديده.")
        XCTAssertTrue(DeleteAccountCopy.billingLine(.init(planName: nil, renewsAt: nil)).contains("Apple"))
        XCTAssertFalse(DeleteAccountCopy.billingConsequence.contains(where: { ("٠"..."٩").contains(String($0)) }))
    }
}

// MARK: - Clearing the device

@MainActor
final class AccountDeletionLocalDataTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!
    private var cache: URLCache!
    private var folder: URL!

    override func setUpWithError() throws {
        suiteName = "anees.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        cache = URLCache(memoryCapacity: 1_000_000, diskCapacity: 0)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("anees-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: folder)
    }

    func testDeletionClearsEverythingTheDeviceKeptAboutTheFamily() async throws {
        let store = InMemorySessionStore()
        let session = AppSession(auth: MockAuthService(latency: .milliseconds(1)), store: store,
                                 defaults: defaults, urlCache: cache, temporaryDirectory: folder)
        try await session.signIn(email: MockAuthService.demoEmail, password: MockAuthService.demoPassword)
        XCTAssertNotNil(store.load())

        // Games records for two children, a legacy record and the haptics preference.
        defaults.set(3, forKey: "anees.games.child.c1.stars.memory")
        defaults.set(12, forKey: "anees.games.child.c2.best.balloon")
        defaults.set(2, forKey: "anees.games.stars.memory")
        defaults.set(false, forKey: "anees.games.haptics")
        // About the device, not the family: kept.
        defaults.set(true, forKey: "anees.onboarding.seen")
        defaults.set(true, forKey: "home.orbit.hasTurnedRing")

        let url = URL(string: "https://anees.test/api/v1/children/c1/progress")!
        cache.storeCachedResponse(
            CachedURLResponse(response: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                              data: Data(#"{"name":"ليان"}"#.utf8)),
            for: URLRequest(url: url))
        XCTAssertNotNil(cache.cachedResponse(for: URLRequest(url: url)))

        let recording = folder.appendingPathComponent("anees-\(UUID().uuidString).wav")
        let unrelated = folder.appendingPathComponent("other.wav")
        try Data([1, 2, 3]).write(to: recording)
        try Data([1]).write(to: unrelated)

        session.purgeLocalAccountData()

        XCTAssertNil(store.load(), "the session is gone from the Keychain")
        XCTAssertFalse(defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix("anees.games.") })
        XCTAssertTrue(defaults.bool(forKey: "anees.onboarding.seen"))
        XCTAssertTrue(defaults.bool(forKey: "home.orbit.hasTurnedRing"))
        XCTAssertNil(cache.cachedResponse(for: URLRequest(url: url)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: recording.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
        XCTAssertNil(session.entitlements.subscription)
        XCTAssertNotEqual(session.phase, .unauthenticated, "the success screen stays up")

        session.completeAccountDeletion()
        XCTAssertEqual(session.phase, .unauthenticated)
        XCTAssertNil(session.parent)
        XCTAssertTrue(session.children.isEmpty)
    }

    func testTheContextNamesTheChildrenAndClearsTheStore() async throws {
        let session = AppSession(auth: MockAuthService(latency: .milliseconds(1)), store: InMemorySessionStore(),
                                 defaults: defaults, urlCache: cache, temporaryDirectory: folder)
        try await session.signIn(email: MockAuthService.demoEmail, password: MockAuthService.demoPassword)
        let context = session.accountDeletionContext(store: StoreService())
        XCTAssertEqual(context.childNames, session.children.map(\.name))
        context.finish()
        XCTAssertEqual(session.phase, .unauthenticated)
    }
}

// MARK: - Through the real client

@MainActor
final class AccountDeletionRequestTests: XCTestCase {

    private var unauthorized = 0

    private func api() -> AneesAPI {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AccountServer.self]
        return AneesAPI(baseURL: URL(string: "https://anees.test")!,
                        session: URLSession(configuration: configuration),
                        tokenProvider: { "parent-token" },
                        onUnauthorized: { [weak self] in await MainActor.run { self?.unauthorized += 1 } })
    }

    override func setUp() {
        AccountServer.reset()
        unauthorized = 0
    }

    func testDeleteSendsThePasswordOnceToTheAccountEndpoint() async throws {
        AccountServer.reply = (200, #"{"status":"deleted","subscription_still_billing":true}"#)
        let result = try await api().deleteAccount(password: "secret-1")
        XCTAssertEqual(result, .init(status: "deleted", subscriptionStillBilling: true))

        let request = try XCTUnwrap(AccountServer.requests.first)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.path, "/api/v1/account/delete")
        XCTAssertEqual(request.authorization, "Bearer parent-token")
        XCTAssertEqual(request.body, ["password": "secret-1"], "nothing but the password: no account id")
    }

    func testThePreviewDecodes() async throws {
        AccountServer.reply = (200, #"{"subscription_still_billing":true,"plan":"plus","plan_name":"أنيس بلس","renews_at":"2026-12-16T05:37:33.445639Z","locked_until":null}"#)
        let preview = try await api().accountDeletionPreview()
        XCTAssertTrue(preview.subscriptionStillBilling)
        XCTAssertEqual(preview.planName, "أنيس بلس")
        XCTAssertNotNil(preview.renewsAt)
        XCTAssertNil(preview.lockedUntil)
        XCTAssertEqual(AccountServer.requests.first?.path, "/api/v1/account/deletion")
        XCTAssertEqual(AccountServer.requests.first?.method, "GET")
    }

    func testAWrongPasswordNeverSignsTheParentOut() async {
        AccountServer.reply = (403, #"{"code":"wrong_password","message":"كلمة المرور غير صحيحة، ولم يُحذف شيء.","details":{"remaining_attempts":4}}"#)
        do {
            _ = try await api().deleteAccount(password: "wrong")
            XCTFail("expected an error")
        } catch let error as APIError {
            XCTAssertEqual(error, .server(status: 403, code: "wrong_password", message: "كلمة المرور غير صحيحة، ولم يُحذف شيء."))
            XCTAssertFalse(error.requiresReauthentication)
        } catch {
            XCTFail("unexpected \(error)")
        }
        XCTAssertEqual(unauthorized, 0)
    }
}

// MARK: - Doubles

final class FakeAccountAPI: AccountDeletionAPI, @unchecked Sendable {
    var preview = AccountDeletionPreview(subscriptionStillBilling: false, plan: nil, planName: nil,
                                         renewsAt: nil, lockedUntil: nil)
    var previewError: Error?
    var result = AccountDeletionResult(status: "deleted", subscriptionStillBilling: false)
    var deleteError: Error?
    var lockAfterDelete: Date?
    var delay: Duration?
    private(set) var passwords: [String] = []

    func accountDeletionPreview() async throws -> AccountDeletionPreview {
        if let previewError { throw previewError }
        if let lockAfterDelete, !passwords.isEmpty {
            return .init(subscriptionStillBilling: preview.subscriptionStillBilling, plan: preview.plan,
                         planName: preview.planName, renewsAt: preview.renewsAt, lockedUntil: lockAfterDelete)
        }
        return preview
    }

    func deleteAccount(password: String) async throws -> AccountDeletionResult {
        passwords.append(password)
        if let delay { try? await Task.sleep(for: delay) }
        if let deleteError { throw deleteError }
        return result
    }
}

final class AccountServer: URLProtocol {
    struct Seen {
        let method: String
        let path: String
        let authorization: String?
        let body: [String: String]?
    }

    nonisolated(unsafe) static var reply: (Int, String) = (200, "{}")
    nonisolated(unsafe) static var requests: [Seen] = []

    static func reset() {
        reply = (200, "{}")
        requests = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var data = request.httpBody
        if data == nil, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            var collected = Data()
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                collected.append(buffer, count: count)
            }
            stream.close()
            data = collected
        }
        let body = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] }
        Self.requests.append(Seen(method: request.httpMethod ?? "", path: request.url?.path ?? "",
                                  authorization: request.value(forHTTPHeaderField: "Authorization"), body: body))
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.reply.0, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.reply.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
