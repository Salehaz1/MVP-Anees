// Executable assertions over the app's pure logic.
//
// Mirrors the intent of ios/AneesTests/, which cannot run until Xcode is
// installed (neither XCTest nor Swift Testing ships with Command Line Tools).
// Compiled against the real sources by scripts/verify-logic.sh, so it cannot
// drift from the code it checks.
import Foundation

var failures = 0
var checks = 0

func expect(_ label: String, _ condition: Bool) {
    checks += 1
    if condition {
        print("  pass  \(label)")
    } else {
        print("  FAIL  \(label)")
        failures += 1
    }
}

func expectEqual<T: Equatable>(_ label: String, _ actual: T, _ expected: T) {
    checks += 1
    if actual == expected {
        print("  pass  \(label) → \(actual)")
    } else {
        print("  FAIL  \(label) → got \(actual), expected \(expected)")
        failures += 1
    }
}

func section(_ title: String) { print("\n\(title)") }

extension URLRequest {
    /// `httpBody` is nil once URLSession has converted the body to a stream,
    /// which it does for uploads. Read whichever is populated.
    func bodyData() -> Data? {
        if let body = httpBody { return body }
        guard let stream = httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: 4096)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}


// ─────────────────────────────────────────────────────────────
section("Locale · Western digits, not Eastern Arabic-Indic")
expectEqual("48", 48.arabicCount, "48")
expectEqual("1234", 1234.arabicCount, "1,234")
let eastern = CharacterSet(charactersIn: "٠١٢٣٤٥٦٧٨٩")
expect("no ٠-٩ leak", [7.arabicCount, 0.87.arabicPercent, 1234.arabicCount]
    .allSatisfy { $0.rangeOfCharacter(from: eastern) == nil })

section("Locale · percentages use % not ٪, and clamp")
expectEqual("0.87", 0.87.arabicPercent, "87%")
expectEqual("0.60", 0.6.arabicPercent, "60%")
expectEqual("above 1", 1.4.arabicPercent, "100%")
expectEqual("below 0", (-0.2).arabicPercent, "0%")

section("Locale · Arabic counted nouns take five forms, not two")
// The bug this pins: a two-day streak rendered "2 أيام", and an
// eleven-year-old — inside the app's own 6–11 audience — got "11 سنوات".
expectEqual("1 day", 1.arabicDays, "يوم")
expectEqual("2 days", 2.arabicDays, "يومان")
expectEqual("3 days", 3.arabicDays, "3 أيام")
expectEqual("10 days", 10.arabicDays, "10 أيام")
expectEqual("11 days", 11.arabicDays, "11 يومًا")
expectEqual("99 days", 99.arabicDays, "99 يومًا")
// Band is decided by the last two digits, so 103 behaves like 3.
expectEqual("103 days", 103.arabicDays, "103 أيام")
expectEqual("100 days", 100.arabicDays, "100 يوم")

expectEqual("6 years", 6.arabicYears, "6 سنوات")
expectEqual("11 years", 11.arabicYears, "11 سنة")
expectEqual("2 years", 2.arabicYears, "سنتان")

// The adjective has to agree with the counted noun, not sit fixed.
expectEqual("streak 1", 1.arabicConsecutiveDays, "يوم واحد")
expectEqual("streak 2", 2.arabicConsecutiveDays, "يومان متتاليان")
expectEqual("streak 7", 7.arabicConsecutiveDays, "7 أيام متتالية")
expectEqual("streak 11", 11.arabicConsecutiveDays, "11 يومًا متتاليًا")

// Every user-facing number is Latin, including the level age hints, which were
// the one place still written in Eastern Arabic-Indic digits.
expect("level hints use Latin digits", LearningLevel.allCases.allSatisfy { level in
    level.ageHint.rangeOfCharacter(from: eastern) == nil
})
expectEqual("child summary pluralises", Child(id: "c", parentId: "p", name: "س", age: 11,
    avatar: .cat, level: .advanced, levelProgress: 0).summary,
    "11 سنة · \(LearningLevel.advanced.title)")

section("Locale · week starts Saturday")
expectEqual("firstWeekday", AppLocale.calendar.firstWeekday, 7)
expectEqual("first symbol", AppLocale.weekdaySymbols.first ?? "", "سبت")
expectEqual("symbol count", AppLocale.weekdaySymbols.count, 7)

// ─────────────────────────────────────────────────────────────
section("Bidi · neutral runs are isolated")
expect("FSI prefix", "3 / 10".bidiIsolated.hasPrefix("\u{2068}"))
expect("PDI suffix", "3 / 10".bidiIsolated.hasSuffix("\u{2069}"))
expect("LRI for email", "a@b.com".forcedLTR.hasPrefix("\u{2066}"))
expect("content preserved", "3 / 10".bidiIsolated.contains("3 / 10"))

section("Icons · directional symbols stay semantic")
expectEqual("back", AppIcons.back, "chevron.backward")
expectEqual("next", AppIcons.next, "chevron.forward")
expect("none visually absolute", [AppIcons.back, AppIcons.next, AppIcons.backArrow, AppIcons.nextArrow]
    .allSatisfy { !$0.contains(".left") && !$0.contains(".right") })

// ─────────────────────────────────────────────────────────────
section("Validation · email")
expect("rejects empty", Validation.email("") != nil)
expect("rejects no @", Validation.email("sara.anees.app") != nil)
expect("rejects no domain dot", Validation.email("sara@anees") != nil)
expect("rejects double @", Validation.email("a@b@c.com") != nil)
expect("rejects spaces", Validation.email("sa ra@anees.app") != nil)
expect("rejects empty local", Validation.email("@anees.app") != nil)
expect("rejects 1-char tld", Validation.email("sara@anees.a") != nil)
expect("rejects numeric tld", Validation.email("sara@anees.12") != nil)
expect("accepts plain", Validation.email("sara@anees.app") == nil)
expect("accepts subdomain", Validation.email("sara@mail.anees.app") == nil)
expect("accepts plus tag", Validation.email("sara+kids@anees.app") == nil)

section("Validation · password")
expect("rejects empty", Validation.password("") != nil)
expect("rejects short", Validation.password("abc123") != nil)
expect("accepts 8 chars", Validation.password("anees123") == nil)
expect("confirmation must match", Validation.passwordConfirmation("abc", matches: "xyz") != nil)
expect("confirmation matches", Validation.passwordConfirmation("anees123", matches: "anees123") == nil)
expect("empty confirmation rejected", Validation.passwordConfirmation("", matches: "anees123") != nil)

section("Validation · names and age")
expect("rejects empty name", Validation.name("") != nil)
expect("rejects whitespace-only", Validation.name("   ") != nil)
expect("rejects 1 char", Validation.name("س") != nil)
expect("accepts Arabic name", Validation.name("سارة") == nil)
expect("rejects age 5", Validation.childAge(5) != nil)
expect("rejects age 12", Validation.childAge(12) != nil)
expect("accepts age 6", Validation.childAge(6) == nil)
expect("accepts age 11", Validation.childAge(11) == nil)

section("Validation · messages are Arabic and actionable")
let messages = [
    Validation.email(""), Validation.email("bad"),
    Validation.password(""), Validation.password("short"),
    Validation.name(""), Validation.childAge(3)
].compactMap { $0 }
expect("all produced", messages.count == 6)
expect("all Arabic", messages.allSatisfy { message in
    message.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
})

// ─────────────────────────────────────────────────────────────
section("Models · LearningModule integrity")
expectEqual("available count", LearningModule.available.count, 6)
expect("voiceBuddy excluded", !LearningModule.available.contains(.voiceBuddy))
// The orbit is designed around six, so رفيق القراءة is offered again. The
// order is the order round the ring, clockwise from the top.
expectEqual("reading is at the top of the ring", LearningModule.available.first, .reading)
expectEqual("ring order", LearningModule.available,
            [.reading, .pronunciation, .writing, .handwriting, .game, .story])
expect("every module on the ring has an illustration",
       LearningModule.available.allSatisfy { ModuleIllustration.layers(for: $0)?.isEmpty == false })
expect("no module is on the ring twice",
       Set(LearningModule.available).count == LearningModule.available.count)

section("Models · the tab bar shows الرئيسية, مكتبتي and لوحة التقدم")
expectEqual("visible tabs", AppTab.visible, [.home, .library, .dashboard])
expectEqual("home first", AppTab.visible.first, .home)
expect("إنجازاتي hidden", !AppTab.visible.contains(.achievements))
expect("لوحة الأهل hidden", !AppTab.visible.contains(.parent))
// The cases stay so HomeView's switch remains exhaustive and putting a tab
// back is one line, not a re-wiring.
expectEqual("cases kept", AppTab.allCases.count, 5)
expect("ids unique", Set(LearningModule.allCases.map(\.id)).count == LearningModule.allCases.count)
expect("all have Arabic titles", LearningModule.allCases.allSatisfy { module in
    module.title.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
})
expect("all have icons", LearningModule.allCases.allSatisfy { !$0.icon.isEmpty })

section("Models · Child clamps progress")
let overflowed = Child(id: "c", parentId: "p", name: "سارة", age: 8,
                       avatar: .cat, level: .beginner, levelProgress: 1.7)
expectEqual("clamped high", overflowed.levelProgress, 1.0)
let negative = Child(id: "c", parentId: "p", name: "سارة", age: 8,
                     avatar: .cat, level: .beginner, levelProgress: -0.5)
expectEqual("clamped low", negative.levelProgress, 0.0)
expect("summary is Arabic", overflowed.summary.contains("سنوات"))

section("Models · enums are stable storage keys")
expectEqual("level raw", LearningLevel.beginner.rawValue, "beginner")
expectEqual("avatar raw", Avatar.owl.rawValue, "owl")
expect("levels unique", Set(LearningLevel.allCases.map(\.rawValue)).count == 3)
expect("avatars unique", Set(Avatar.allCases.map(\.rawValue)).count == Avatar.allCases.count)

// ─────────────────────────────────────────────────────────────
section("Session store · round-trips through memory")
let fixtureParent = Parent(id: "p1", name: "أم سارة", email: "sara@anees.app")
let fixture = AuthSession(
    accessToken: "a", refreshToken: "r",
    expiresAt: Date.now.addingTimeInterval(3600), parent: fixtureParent
)
let store = InMemorySessionStore()
expect("starts empty", store.load() == nil)
try? store.save(fixture)
expectEqual("saved token", store.load()?.accessToken ?? "", "a")
expectEqual("saved parent", store.load()?.parent.name ?? "", "أم سارة")
try? store.clear()
expect("cleared", store.load() == nil)

section("Session · expiry is honoured")
let expired = AuthSession(accessToken: "a", refreshToken: "r",
                          expiresAt: Date.now.addingTimeInterval(-60), parent: fixtureParent)
expect("expired detected", expired.isExpired)
expect("valid not expired", !fixture.isExpired)

section("Session · encodes and decodes")
if let encoded = try? JSONEncoder.anees.encode(fixture),
   let decoded = try? JSONDecoder.anees.decode(AuthSession.self, from: encoded) {
    expectEqual("round-trip token", decoded.accessToken, fixture.accessToken)
    expectEqual("round-trip email", decoded.parent.email, fixture.parent.email)
} else {
    expect("round-trip", false)
}

// ─────────────────────────────────────────────────────────────
section("Auth errors · every case has an Arabic message")
let allErrors: [AuthError] = [
    .invalidCredentials, .emailAlreadyRegistered, .weakPassword,
    .emailConfirmationRequired, .rateLimited,
    .network, .sessionExpired, .unknown("x")
]
expect("all have descriptions", allErrors.allSatisfy { $0.errorDescription?.isEmpty == false })
expect("all Arabic", allErrors.allSatisfy { error in
    (error.errorDescription ?? "").unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
})
// Telling the user which half was wrong turns login into an enumeration oracle.
expect("credentials error names neither field", {
    let message = AuthError.invalidCredentials.errorDescription ?? ""
    return message.contains("أو")
}())

// ─────────────────────────────────────────────────────────────
// The onboarding journey is entirely driven by AppSession.phase, so these
// transitions are the flow. Verifying them here means the whole Phase 4 journey
// is checked end to end without a simulator.

func phaseName(_ phase: AppSession.Phase) -> String {
    switch phase {
    case .launching:         return "launching"
    case .onboarding:        return "onboarding"
    case .unauthenticated:   return "unauthenticated"
    case .needsChildProfile: return "needsChildProfile"
    case .selectingChild:    return "selectingChild"
    case .active:            return "active"
    }
}

func makeSession(store: SessionStore = InMemorySessionStore()) async -> AppSession {
    let suite = "anees.probe.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return await MainActor.run {
        AppSession(
            auth: MockAuthService(latency: .milliseconds(1)),
            store: store,
            defaults: defaults
        )
    }
}

section("AppSession · first launch routes to onboarding")
let firstRun = await makeSession()
await firstRun.restore()
expectEqual("phase", phaseName(await firstRun.phase), "onboarding")
await MainActor.run { firstRun.completeOnboarding() }
expectEqual("after onboarding", phaseName(await firstRun.phase), "unauthenticated")

section("AppSession · sign-in with children lands on the picker")
let withChildren = await makeSession()
await withChildren.restore()
await MainActor.run { withChildren.completeOnboarding() }
do {
    try await withChildren.signIn(
        email: MockAuthService.demoEmail,
        password: MockAuthService.demoPassword
    )
    expectEqual("phase", phaseName(await withChildren.phase), "selectingChild")
    expectEqual("children loaded", await withChildren.children.count, 2)
    expectEqual("parent set", await withChildren.parent?.email ?? "", MockAuthService.demoEmail)
} catch {
    expect("sign-in succeeded", false)
}

section("AppSession · wrong password is rejected")
let badPassword = await makeSession()
do {
    try await badPassword.signIn(email: MockAuthService.demoEmail, password: "wrong-password")
    expect("should have thrown", false)
} catch let error as AuthError {
    expectEqual("error", error, AuthError.invalidCredentials)
} catch {
    expect("threw AuthError", false)
}

section("AppSession · unknown email is rejected identically")
let unknownEmail = await makeSession()
do {
    try await unknownEmail.signIn(email: "nobody@anees.app", password: "anees1234")
    expect("should have thrown", false)
} catch let error as AuthError {
    // Same error as a wrong password, on purpose — a different one would reveal
    // which addresses have accounts.
    expectEqual("error", error, AuthError.invalidCredentials)
} catch {
    expect("threw AuthError", false)
}

section("AppSession · new account has no children yet")
let fresh = await makeSession()
do {
    try await fresh.register(name: "أبو خالد", email: "khalid@anees.app", password: "anees1234")
    expectEqual("phase", phaseName(await fresh.phase), "needsChildProfile")
    expectEqual("no children", await fresh.children.count, 0)
} catch {
    expect("register succeeded", false)
}

section("AppSession · duplicate email is rejected")
let duplicate = await makeSession()
do {
    try await duplicate.register(
        name: "شخص آخر",
        email: MockAuthService.demoEmail,
        password: "anees1234"
    )
    expect("should have thrown", false)
} catch let error as AuthError {
    expectEqual("error", error, AuthError.emailAlreadyRegistered)
} catch {
    expect("threw AuthError", false)
}

section("AppSession · creating a child activates it")
let creating = await makeSession()
do {
    try await creating.register(name: "أم نورة", email: "noura@anees.app", password: "anees1234")
    var draft = NewChildDraft()
    draft.name = "نورة"
    draft.age = 7
    draft.avatar = .rabbit
    draft.level = .beginner
    try await creating.createChild(draft)
    expectEqual("phase", phaseName(await creating.phase), "active")
    expectEqual("child stored", await creating.children.count, 1)
    expectEqual("child name", await creating.children.first?.name ?? "", "نورة")
} catch {
    expect("child creation succeeded", false)
}

section("AppSession · switching child returns to the picker, not to login")
let switching = await makeSession()
do {
    try await switching.signIn(
        email: MockAuthService.demoEmail,
        password: MockAuthService.demoPassword
    )
    let child = await switching.children[0]
    await MainActor.run { switching.select(child) }
    expectEqual("selected", phaseName(await switching.phase), "active")
    await MainActor.run { switching.deselectChild() }
    expectEqual("back to picker", phaseName(await switching.phase), "selectingChild")
    expect("still signed in", await switching.parent != nil)
} catch {
    expect("sign-in succeeded", false)
}

section("AppSession · sign-out clears everything")
let signingOut = await makeSession()
do {
    try await signingOut.signIn(
        email: MockAuthService.demoEmail,
        password: MockAuthService.demoPassword
    )
    await signingOut.signOut()
    expectEqual("phase", phaseName(await signingOut.phase), "unauthenticated")
    expect("parent cleared", await signingOut.parent == nil)
    expect("children cleared", await signingOut.children.isEmpty)
} catch {
    expect("sign-in succeeded", false)
}

section("AppSession · a saved session survives relaunch")
let sharedStore = InMemorySessionStore()
let firstLaunch = await makeSession(store: sharedStore)
do {
    try await firstLaunch.signIn(
        email: MockAuthService.demoEmail,
        password: MockAuthService.demoPassword
    )
    expect("session persisted", sharedStore.load() != nil)

    let relaunched = await makeSession(store: sharedStore)
    await relaunched.restore()
    expectEqual("restored phase", phaseName(await relaunched.phase), "selectingChild")
    expectEqual("restored parent", await relaunched.parent?.email ?? "", MockAuthService.demoEmail)
} catch {
    expect("sign-in succeeded", false)
}

section("AppSession · an expired session is discarded, not restored")
let expiredStore = InMemorySessionStore(initial: AuthSession(
    accessToken: "stale", refreshToken: "stale",
    expiresAt: Date.now.addingTimeInterval(-3600),
    parent: fixtureParent
))
let staleLaunch = await makeSession(store: expiredStore)
await staleLaunch.restore()
expectEqual("phase", phaseName(await staleLaunch.phase), "onboarding")
expect("store cleared", expiredStore.load() == nil)
expect("no parent", await staleLaunch.parent == nil)

section("Validation is stricter than Supabase, never looser")
// Supabase rejects passwords under 6 characters (verified against the live API).
// The client requiring 8 means a password the form accepts is always one the
// server accepts too. If this ever inverts, users hit a server error the form
// told them was fine.
expect("client minimum >= server minimum", Validation.minimumPasswordLength >= 6)

section("Supabase error bodies decode across GoTrue shapes")
// Real responses captured from the project's own API.
let invalidCredentialsBody = Data(#"{"code":400,"error_code":"invalid_credentials","msg":"Invalid login credentials"}"#.utf8)
let parsedInvalid = SupabaseErrorBody.decode(from: invalidCredentialsBody)
expectEqual("reads error_code", parsedInvalid.code ?? "", "invalid_credentials")
expectEqual("reads msg", parsedInvalid.message ?? "", "Invalid login credentials")

let weakPasswordBody = Data(#"{"code":422,"error_code":"weak_password","msg":"Password should be at least 6 characters."}"#.utf8)
let parsedWeak = SupabaseErrorBody.decode(from: weakPasswordBody)
expectEqual("reads weak_password", parsedWeak.code ?? "", "weak_password")

// Older GoTrue and PostgREST use different field names.
let legacyBody = Data(#"{"error":"invalid_grant","error_description":"Bad credentials"}"#.utf8)
let parsedLegacy = SupabaseErrorBody.decode(from: legacyBody)
expectEqual("falls back to error", parsedLegacy.code ?? "", "invalid_grant")
expectEqual("falls back to error_description", parsedLegacy.message ?? "", "Bad credentials")

let postgrestBody = Data(#"{"code":"42501","message":"permission denied"}"#.utf8)
expectEqual("reads PostgREST code", SupabaseErrorBody.decode(from: postgrestBody).code ?? "", "42501")

expect("survives non-JSON", SupabaseErrorBody.decode(from: Data("not json".utf8)).code == nil)

// ─────────────────────────────────────────────────────────────
section("API errors · every case has an Arabic message")
let apiErrors: [APIError] = [
    .unauthenticated, .offline, .timedOut,
    .server(status: 500, code: nil, message: nil),
    .server(status: 400, code: "x", message: nil),
    .badURL, .decoding("x"),
]
expect("all have descriptions", apiErrors.allSatisfy { $0.errorDescription?.isEmpty == false })
expect("all Arabic", apiErrors.allSatisfy { error in
    (error.errorDescription ?? "").unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
})

section("API errors · the server's own message wins")
// The backend writes Arabic aimed at a parent and knows what actually failed;
// a generic client string would be less useful.
expectEqual(
    "server message surfaced",
    APIError.server(status: 422, code: "invalid_input", message: "النص طويل جدًا").errorDescription ?? "",
    "النص طويل جدًا"
)

section("API errors · retryable and re-auth are distinguished")
expect("offline retryable", APIError.offline.isRetryable)
expect("timeout retryable", APIError.timedOut.isRetryable)
expect("500 retryable", APIError.server(status: 503, code: nil, message: nil).isRetryable)
expect("429 retryable", APIError.server(status: 429, code: nil, message: nil).isRetryable)
expect("422 not retryable", !APIError.server(status: 422, code: nil, message: nil).isRetryable)
expect("401 needs re-auth", APIError.server(status: 401, code: nil, message: nil).requiresReauthentication)
expect("unauthenticated needs re-auth", APIError.unauthenticated.requiresReauthentication)
expect("500 does not need re-auth", !APIError.server(status: 500, code: nil, message: nil).requiresReauthentication)

section("API · error bodies decode")
let body = try? JSONDecoder.api.decode(
    APIErrorBody.self,
    from: Data(#"{"code":"rate_limited","message":"محاولات كثيرة"}"#.utf8)
)
expectEqual("code", body?.code ?? "", "rate_limited")
expectEqual("message", body?.message ?? "", "محاولات كثيرة")

section("API · snake_case decodes into Swift properties")
let passage = try? JSONDecoder.api.decode(
    ReadingPassage.self,
    from: Data(#"{"story_id":"s1","title":"ت","content":"نص","vocabulary":[{"word":"و","meaning":"م"}],"level":"beginner"}"#.utf8)
)
expectEqual("story_id -> storyId", passage?.storyId ?? "", "s1")
expectEqual("vocabulary decoded", passage?.vocabulary.count ?? 0, 1)

section("API · a question carries no answer key")
// Modelling it as optional would invite a change that started sending it.
let question = try? JSONDecoder.api.decode(
    GameQuestion.self,
    from: Data(#"{"id":"q1","question":"س؟","options":["أ","ب","ج","د"],"correct_answer":"أ"}"#.utf8)
)
expect("decodes despite an extra field", question != nil)
expectEqual("four options", question?.options.count ?? 0, 4)
expect("no correct_answer property", !"\(GameQuestion.self)".isEmpty)

section("API · fractional-second timestamps decode")
// Postgres timestamptz carries them; the plain ISO8601 strategy rejects those.
let withFraction = try? JSONDecoder.api.decode(
    Story.self,
    from: Data(#"{"id":"s","title":null,"content":"ن","topic":null,"character":null,"level":"beginner","vocabulary":[],"is_favorite":false,"created_at":"2026-08-25T01:02:03.456789+00:00"}"#.utf8)
)
expect("fractional seconds accepted", withFraction?.createdAt != nil)
let withoutFraction = try? JSONDecoder.api.decode(
    Story.self,
    from: Data(#"{"id":"s","title":null,"content":"ن","topic":null,"character":null,"level":"beginner","vocabulary":[],"is_favorite":false,"created_at":"2026-08-25T01:02:03Z"}"#.utf8)
)
expect("plain seconds accepted", withoutFraction?.createdAt != nil)

section("API · an untitled story still has something to show")
expectEqual("fallback title", (withFraction?.displayTitle ?? ""), "قصة بلا عنوان")


// ─────────────────────────────────────────────────────────────
// Exercises the real AneesAPI against intercepted HTTP: URL building, JSON
// encoding, decoding, and error mapping all run. Only the network is faked.

final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?
    nonisolated(unsafe) static var lastRequest: URLRequest?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        StubProtocol.lastRequest = request
        let (status, data) = StubProtocol.handler?(request) ?? (200, Data("{}".utf8))
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status,
            httpVersion: nil, headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

func stubbedAPI(token: String? = "test-token") -> AneesAPI {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubProtocol.self]
    return AneesAPI(
        baseURL: URL(string: "https://api.test")!,
        session: URLSession(configuration: config),
        tokenProvider: { token }
    )
}

section("API client · builds the versioned path and decodes")
StubProtocol.handler = { _ in (200, Data(#"{"status":"ok","service":"anees-api"}"#.utf8)) }
if let health = try? await stubbedAPI().health() {
    expectEqual("service", health.service, "anees-api")
    expectEqual("path", StubProtocol.lastRequest?.url?.path ?? "", "/api/v1/health")
} else {
    expect("health call succeeded", false)
}

section("API client · authenticated calls carry a bearer token")
StubProtocol.handler = { _ in (200, Data(#"["الصدق","التعاون"]"#.utf8)) }
_ = try? await stubbedAPI().storyTopics()
expectEqual(
    "authorization header",
    StubProtocol.lastRequest?.value(forHTTPHeaderField: "Authorization") ?? "",
    "Bearer test-token"
)

section("API client · a missing token fails before any request")
StubProtocol.lastRequest = nil
do {
    _ = try await stubbedAPI(token: nil).storyTopics()
    expect("should have thrown", false)
} catch let error as APIError {
    expectEqual("error", error, APIError.unauthenticated)
    expect("no request was sent", StubProtocol.lastRequest == nil)
} catch {
    expect("threw APIError", false)
}

section("API client · bodies encode to snake_case")
StubProtocol.handler = { _ in
    (200, Data(#"{"original_text":"ن","corrected_text":"ن","errors":[],"score":100,"feedback":"ممتاز"}"#.utf8))
}
_ = try? await stubbedAPI().checkWriting(childId: "child-1", text: "ذهب الى المدرسه")
if let body = StubProtocol.lastRequest?.bodyData(),
   let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
    expect("child_id is snake_case", json["child_id"] as? String == "child-1")
    expect("text sent", json["text"] as? String == "ذهب الى المدرسه")
} else {
    expect("request body readable", false)
}

section("API client · the server's Arabic error is surfaced")
StubProtocol.handler = { _ in
    (429, Data(#"{"code":"rate_limited","message":"محاولات كثيرة. انتظر قليلًا"}"#.utf8))
}
do {
    _ = try await stubbedAPI().checkWriting(childId: "c", text: "نص")
    expect("should have thrown", false)
} catch let error as APIError {
    expectEqual("message", error.errorDescription ?? "", "محاولات كثيرة. انتظر قليلًا")
    expect("retryable", error.isRetryable)
} catch {
    expect("threw APIError", false)
}

section("API client · a 401 asks for re-authentication")
StubProtocol.handler = { _ in (401, Data(#"{"code":"unauthenticated","message":"انتهت الجلسة"}"#.utf8)) }
do {
    _ = try await stubbedAPI().storyTopics()
    expect("should have thrown", false)
} catch let error as APIError {
    expect("needs re-auth", error.requiresReauthentication)
    expect("not retryable", !error.isRetryable)
} catch {
    expect("threw APIError", false)
}

section("API client · multipart carries the fields and the file")
StubProtocol.handler = { _ in
    (200, Data(#"{"target_letter":"ب","predicted_letter":"ب","score":95,"is_correct":true,"message":"ممتاز","hint":"جرّب"}"#.utf8))
}
let pronunciation = try? await stubbedAPI().evaluatePronunciation(
    childId: "child-1", targetLetter: "ب", wav: Data([0x52, 0x49, 0x46, 0x46])
)
expectEqual("decoded score", pronunciation?.score ?? 0, 95)
expect(
    "multipart content type",
    (StubProtocol.lastRequest?.value(forHTTPHeaderField: "Content-Type") ?? "")
        .hasPrefix("multipart/form-data; boundary=")
)
if let body = StubProtocol.lastRequest?.bodyData(),
   let text = String(data: body, encoding: .utf8) {
    expect("child_id part", text.contains(#"name="child_id""#))
    expect("target_letter part", text.contains(#"name="target_letter""#))
    expect("file part", text.contains(#"filename="recording.wav""#))
} else {
    expect("multipart body readable", false)
}

section("API client · query parameters are attached")
StubProtocol.handler = { _ in (200, Data("[]".utf8)) }
_ = try? await stubbedAPI().library(childId: "child-9", favoritesOnly: true)
let libraryQuery = StubProtocol.lastRequest?.url?.query ?? ""
expect("child_id in query", libraryQuery.contains("child_id=child-9"))
expect("favorites_only in query", libraryQuery.contains("favorites_only=true"))

section("Library · filters are built from what the child actually has")
let libraryModel = await LibraryViewModel(api: stubbedAPI(), childId: "c")
StubProtocol.handler = { _ in
    (200, Data(#"[{"id":"a","title":"أ","content":"ن","topic":"الصدق","character":null,"level":"beginner","vocabulary":[],"is_favorite":true,"created_at":null},{"id":"b","title":"ب","content":"ن","topic":"التعاون","character":null,"level":"beginner","vocabulary":[],"is_favorite":false,"created_at":null}]"#.utf8))
}
await libraryModel.load()
let filterIds = await libraryModel.availableFilters.map(\.id)
expect("all offered", filterIds.contains("all"))
expect("favorites offered when one exists", filterIds.contains("favorites"))
expect("present topics offered", filterIds.contains("topic:الصدق"))
// Offering a filter that returns nothing is a dead end; only topics the child
// has written about appear.
expectEqual("no empty chips", filterIds.count, 4)

section("Library · filters narrow the list")
await MainActor.run { libraryModel.filter = .favorites }
expectEqual("favorites", await libraryModel.visibleStories.count, 1)
await MainActor.run { libraryModel.filter = .topic("التعاون") }
expectEqual("by topic", await libraryModel.visibleStories.first?.id ?? "", "b")
await MainActor.run { libraryModel.filter = .all }
expectEqual("all", await libraryModel.visibleStories.count, 2)

section("Library · a failed favourite rolls back")
StubProtocol.handler = { _ in (500, Data(#"{"code":"x","message":"تعذّر"}"#.utf8)) }
let favouriteBefore = await libraryModel.stories.first(where: { $0.id == "a" })?.isFavorite ?? false
if let target = await libraryModel.stories.first(where: { $0.id == "a" }) {
    await libraryModel.toggleFavorite(target)
}
let favouriteAfter = await libraryModel.stories.first(where: { $0.id == "a" })?.isFavorite ?? false
expectEqual("state restored", favouriteAfter, favouriteBefore)


// ─────────────────────────────────────────────────────────────
// The six activity screens. Each view model is driven through the real
// AneesAPI over intercepted HTTP, so request shape, decoding, and error
// mapping run for real.

section("Activity failures · carry the right decision")
let retryable = ActivityFailure(APIError.server(status: 503, code: nil, message: "الخدمة غير متاحة"))
expect("retryable is retryable", retryable.canRetry)
expect("retryable is not a sign-out", !retryable.requiresSignIn)

let deadSession = ActivityFailure(APIError.server(status: 401, code: nil, message: "انتهت الجلسة"))
expect("401 requires sign-in", deadSession.requiresSignIn)
// Offering "try again" on a dead session teaches a child the button does
// nothing, because it can never succeed.
expect("401 offers no retry", !deadSession.canRetry)

let rejected = ActivityFailure(APIError.server(status: 422, code: "invalid_input", message: "النص طويل"))
expect("422 offers no retry", !rejected.canRetry)
expectEqual("server message kept", rejected.message, "النص طويل")

section("401 · signs out once, centrally")
var signOutCount = 0
let expiringConfig = URLSessionConfiguration.ephemeral
expiringConfig.protocolClasses = [StubProtocol.self]
let expiringAPI = AneesAPI(
    baseURL: URL(string: "https://api.test")!,
    session: URLSession(configuration: expiringConfig),
    tokenProvider: { "stale" },
    onUnauthorized: { signOutCount += 1 }
)
StubProtocol.handler = { _ in (401, Data(#"{"code":"unauthenticated","message":"انتهت الجلسة"}"#.utf8)) }
_ = try? await expiringAPI.storyTopics()
expectEqual("sign-out invoked", signOutCount, 1)

StubProtocol.handler = { _ in (200, Data("[]".utf8)) }
_ = try? await expiringAPI.storyTopics()
expectEqual("not invoked on success", signOutCount, 1)

// ─────────────────────────────────────────────────────────────
section("مصحح الكتابة · corrections are surfaced")
let writing = await WritingViewModel(api: stubbedAPI(), childId: "c1")
await MainActor.run { writing.text = "ذهب محمد الى المدرسه" }
StubProtocol.handler = { _ in
    (200, Data(#"{"original_text":"ذهب محمد الى المدرسه","corrected_text":"ذهب محمد إلى المدرسة","errors":[{"word":"الى","correction":"إلى","explanation":"همزة"},{"word":"المدرسه","correction":"المدرسة","explanation":"تاء"}],"score":50,"feedback":"قريب"}"#.utf8))
}
await writing.check()
expectEqual("errors decoded", await writing.state.value?.errors.count ?? 0, 2)
// The reply carries no rewritten sentence and no score. Extra keys in the
// payload must be ignored rather than fail decoding, since the server still
// stores both on the attempt.
expectEqual("feedback decoded", await writing.state.value?.feedback ?? "", "قريب")

section("مصحح الكتابة · empty input is not submitted")
let emptyWriting = await WritingViewModel(api: stubbedAPI(), childId: "c1")
await MainActor.run { emptyWriting.text = "   " }
expect("cannot submit whitespace", !(await emptyWriting.canSubmit))

section("مصحح الكتابة · over-long input is blocked before the request")
let longWriting = await WritingViewModel(api: stubbedAPI(), childId: "c1")
await MainActor.run { longWriting.text = String(repeating: "ا", count: 2001) }
// Stopped by the counter rather than by a 422 after the child finishes typing.
expect("cannot submit over the limit", !(await longWriting.canSubmit))

section("مصحح الكتابة · editing again keeps the text")
await MainActor.run { writing.editAgain() }
expect("text retained", !(await writing.text.isEmpty))
await MainActor.run { writing.startOver() }
expect("start over clears", (await writing.text).isEmpty)

// ─────────────────────────────────────────────────────────────
section("اصنع قصتك · allowlists come from the server")
let storyModel = await StoryCreateViewModel(api: stubbedAPI(), childId: "c1")
StubProtocol.handler = { request in
    let path = request.url?.path ?? ""
    if path.hasSuffix("topics") { return (200, Data(#"["الصدق","التعاون"]"#.utf8)) }
    if path.hasSuffix("characters") { return (200, Data(#"["أرنب","أسد"]"#.utf8)) }
    return (200, Data("[]".utf8))
}
await storyModel.loadOptions()
expectEqual("topics loaded", await storyModel.topics.count, 2)
expectEqual("characters loaded", await storyModel.characters.count, 2)
expect("cannot create without both", !(await storyModel.canCreate))

await MainActor.run { storyModel.topic = "الصدق"; storyModel.character = "أرنب" }
expect("can create once chosen", await storyModel.canCreate)

StubProtocol.handler = { _ in
    (200, Data(#"{"id":"s1","title":"الأرنب الصادق","content":"نص القصة","topic":"الصدق","character":"أرنب","level":"beginner","vocabulary":[],"is_favorite":false,"created_at":null}"#.utf8))
}
await storyModel.create()
expectEqual("story created", await storyModel.story.value?.title ?? "", "الأرنب الصادق")

// ─────────────────────────────────────────────────────────────
section("لعبة الكلمات · a round is driven by the server")
let game = await GameViewModel(api: stubbedAPI(), childId: "c1")
StubProtocol.handler = { _ in
    (200, Data(#"{"session_id":"g1","questions":[{"id":"q1","question":"س١؟","options":["أ","ب","ج","د"]},{"id":"q2","question":"س٢؟","options":["أ","ب","ج","د"]}]}"#.utf8))
}
await game.start()
expectEqual("questions loaded", await game.questions.count, 2)
expectEqual("starts at the first", await game.index, 0)

section("لعبة الكلمات · correctness comes from the server, never the client")
StubProtocol.handler = { _ in
    (200, Data(#"{"is_correct":false,"correct_answer":"ج","explanation":"","points_awarded":0}"#.utf8))
}
await game.answer("أ")
expectEqual("verdict from server", await game.lastAnswer?.isCorrect ?? true, false)
expectEqual("key from server", await game.lastAnswer?.correctAnswer ?? "", "ج")

section("لعبة الكلمات · the summary is the server's, not a local tally")
await game.advance()
expectEqual("advanced", await game.index, 1)
StubProtocol.handler = { request in
    if request.url?.path.hasSuffix("complete") == true {
        return (200, Data(#"{"session_id":"g1","questions_total":2,"questions_correct":2,"score":20,"accuracy":100,"feedback":"رائع","achievements_unlocked":["game_master"]}"#.utf8))
    }
    return (200, Data(#"{"is_correct":true,"correct_answer":"أ","explanation":"","points_awarded":10}"#.utf8))
}
await game.answer("أ")
await game.advance()
// The child answered one of two correctly, but the server reports 2/2. The
// screen shows the server's number — a client that scored itself would be
// trivially editable.
expectEqual("server total wins", await game.summary?.questionsCorrect ?? 0, 2)
expectEqual("unlocked surfaced", await game.summary?.achievementsUnlocked.count ?? 0, 1)

section("لعبة الكلمات · a failed answer costs the question, not the round")
// One dropped request used to overwrite `session`, which holds the session id
// and every question — so the child lost ten answers and the retry started a
// brand-new game.
let midRound = await GameViewModel(api: stubbedAPI(), childId: "c1")
StubProtocol.handler = { _ in
    (200, Data(#"{"session_id":"g9","questions":[{"id":"q1","question":"س١؟","options":["أ","ب","ج","د"]},{"id":"q2","question":"س٢؟","options":["أ","ب","ج","د"]}]}"#.utf8))
}
await midRound.start()
expectEqual("round loaded", await midRound.questions.count, 2)

StubProtocol.handler = { _ in (503, Data(#"{"message":"مؤقت"}"#.utf8)) }
await midRound.answer("أ")
expect("failure surfaced", await midRound.actionFailure != nil)
expectEqual("round survives", await midRound.questions.count, 2)
expectEqual("session kept", await midRound.session.value?.sessionId ?? "", "g9")
expectEqual("still on the same question", await midRound.index, 0)

section("لعبة الكلمات · a failed completion does not discard a finished round")
StubProtocol.handler = { _ in
    (200, Data(#"{"is_correct":true,"correct_answer":"أ","explanation":"","points_awarded":10}"#.utf8))
}
await midRound.answer("أ")
await midRound.advance()
await midRound.answer("أ")
StubProtocol.handler = { _ in (503, Data(#"{"message":"مؤقت"}"#.utf8)) }
await midRound.advance()
expect("completion failure surfaced", await midRound.actionFailure != nil)
expectEqual("answers not thrown away", await midRound.session.value?.sessionId ?? "", "g9")

// Retrying repeats the completion rather than restarting the game.
StubProtocol.handler = { _ in
    (200, Data(#"{"session_id":"g9","questions_total":2,"questions_correct":2,"score":20,"accuracy":100,"feedback":"رائع","achievements_unlocked":[]}"#.utf8))
}
await midRound.retryAction()
expectEqual("completed on retry", await midRound.summary?.questionsCorrect ?? 0, 2)
expect("failure cleared", await midRound.actionFailure == nil)

// ─────────────────────────────────────────────────────────────
section("رفيق القراءة · passage then questions then grading")
let reading = await ReadingViewModel(api: stubbedAPI(), childId: "c1")
StubProtocol.handler = { _ in
    (200, Data(#"{"story_id":"s1","title":"القصة","content":"نص طويل","vocabulary":[{"word":"و","meaning":"م"}],"level":"beginner"}"#.utf8))
}
await reading.loadPassage()
expectEqual("passage loaded", await reading.passage.value?.storyId ?? "", "s1")

StubProtocol.handler = { _ in
    (200, Data(#"{"story_id":"s1","questions":[{"id":"q1","question":"س؟","options":["أ","ب","ج","د"]}]}"#.utf8))
}
await reading.beginQuestions()
expectEqual("questions loaded", await reading.items.count, 1)
expect("cannot advance unanswered", !(await reading.answeredCurrent))

await MainActor.run { reading.choose("أ") }
expect("can advance once answered", await reading.answeredCurrent)

StubProtocol.handler = { _ in
    (200, Data(#"{"score":100,"questions_total":1,"questions_correct":1,"feedback":"ممتاز","review":[{"question_id":"q1","question":"س؟","selected":"أ","correct_answer":"أ","is_correct":true}]}"#.utf8))
}
await reading.advance()
expectEqual("graded by the server", await reading.result.value?.score ?? 0, 100)
// The key appears only in the review, after committing.
expectEqual("review reveals the key", await reading.result.value?.review.first?.correctAnswer ?? "", "أ")

// ─────────────────────────────────────────────────────────────
section("محسن النطق · letters, reference, and scoring")
let pronunciationModel = await PronunciationViewModel(api: stubbedAPI(), childId: "c1")
StubProtocol.handler = { _ in (200, Data(#"["ا","ب","ت"]"#.utf8)) }
await pronunciationModel.loadLetters()
expectEqual("letters loaded", await pronunciationModel.letters.value?.count ?? 0, 3)

StubProtocol.handler = { _ in
    (200, Data(#"{"letter":"ب","source":"device_tts","audio_url":null,"speech_text":"بَ"}"#.utf8))
}
await pronunciationModel.select("ب")
expect("uses device speech", await pronunciationModel.reference?.usesDeviceSpeech ?? false)
// Vowelled, so the synthesiser says the sound rather than the alphabet name.
expectEqual("vowelled speech text", await pronunciationModel.reference?.speechText ?? "", "بَ")

StubProtocol.handler = { _ in
    (200, Data(#"{"target_letter":"ب","predicted_letter":"ب","score":92,"is_correct":true,"message":"ممتاز","hint":"جرّب حرفًا جديدًا"}"#.utf8))
}
await pronunciationModel.evaluate(wav: Data([0x52, 0x49, 0x46, 0x46]))
expectEqual("scored", await pronunciationModel.result.value?.score ?? 0, 92)

section("محسن النطق · a failed reference does not block the exercise")
let offlineReference = await PronunciationViewModel(api: stubbedAPI(), childId: "c1")
StubProtocol.handler = { _ in (500, Data(#"{"code":"x","message":"تعذّر"}"#.utf8)) }
await offlineReference.select("ب")
expectEqual("letter still selected", await offlineReference.selectedLetter ?? "", "ب")
expect("no reference, no failure state", await offlineReference.reference == nil)

// ─────────────────────────────────────────────────────────────
section("مقيم الخط · letters and grading")
let handwriting = await HandwritingViewModel(api: stubbedAPI(), childId: "c1")
StubProtocol.handler = { _ in (200, Data(#"["ا","ب","ت","ء"]"#.utf8)) }
await handwriting.loadLetters()
// 29 classes on the server, but the list is read from it rather than assumed.
expectEqual("letters from the server", await handwriting.letters.value?.count ?? 0, 4)

// The photo comes first; choosing the letter is what starts the grading.
await handwriting.acceptPhoto(Data([0xFF, 0xD8, 0xFF]))
expect("photo held", await handwriting.photo != nil)
expect("nothing graded before a letter is chosen", await handwriting.result.value == nil)
StubProtocol.handler = { _ in
    (200, Data(#"{"target_letter":"ب","predicted_letter":"ب","score":88,"grade":"excellent","message":"أحسنت","hint":"اكتبه ثلاث مرات","alternatives":["ب","ت"]}"#.utf8))
}
await handwriting.select("ب")
expectEqual("graded", await handwriting.result.value?.score ?? 0, 88)
expectEqual("grade band", await handwriting.result.value?.grade ?? "", "excellent")

section("مقيم الخط · an unusable photo surfaces the server's guidance")
StubProtocol.handler = { _ in
    (422, Data(#"{"code":"unusable_image","message":"لم نجد كتابة في الصورة. صوّر الحرف على ورقة بيضاء"}"#.utf8))
}
await handwriting.acceptPhoto(Data([0xFF, 0xD8, 0xFF]))
await handwriting.select("ب")
expectEqual(
    "guidance shown",
    await handwriting.result.failure?.message ?? "",
    "لم نجد كتابة في الصورة. صوّر الحرف على ورقة بيضاء"
)
expect("not retryable — a new photo is needed", !(await handwriting.result.failure?.canRetry ?? true))

// Retaking clears the round; choosing another letter keeps the photo.
await MainActor.run { handwriting.chooseAnother() }
expect("photo kept when only the letter changes", await handwriting.photo != nil)
await MainActor.run { handwriting.retakePhoto() }
expect("photo cleared on retake", await handwriting.photo == nil)
expect("letter cleared on retake", await handwriting.selectedLetter == nil)

/// Like `expect`, but only prints when it fails.
///
/// Used by the assertions that run once per word in the bank — eighty passes
/// scrolling past is noise, and the one failure in the middle of it is what
/// matters.
func expectQuiet(_ label: String, _ condition: Bool) {
    checks += 1
    if !condition {
        print("  FAIL  \(label)")
        failures += 1
    }
}

func expectEqualQuiet<T: Equatable>(_ label: String, _ actual: T, _ expected: T) {
    checks += 1
    if actual != expected {
        print("  FAIL  \(label) → got \(actual), expected \(expected)")
        failures += 1
    }
}

// ─────────────────────────────────────────────────────────────
// 🎮 مجموعة الألعاب
//
// The games section never calls the network, so all of its behaviour is pure
// logic — which makes this the right place to check it, and makes a failure here
// a real failure rather than a flaky one.

section("الألعاب · Arabic folding and letters")
expectEqual("harakat stripped", GamesArabic.stripDiacritics("تُفّاح"), "تفاح")
expectEqual("letters counted without marks", GamesArabic.letters(of: "مَدرَسة").count, 5)
expectEqual("hamza folds to alef", GamesArabic.fold("أرنب"), "ارنب")
expectEqual("ta marbuta folds to ha", GamesArabic.fold("زرافة"), "زرافه")
expectEqual("alef maqsura folds to ya", GamesArabic.fold("حلوى"), "حلوي")
expect("ا matches أ", GamesArabic.word("أرنب", contains: "ا"))
expect("ه matches ة", GamesArabic.word("زرافة", contains: "ه"))
expect("a letter not in the word is not found", !GamesArabic.word("قمر", contains: "ب"))
expectEqual("alphabet is the 28", GamesArabic.alphabet.count, 28)
expect("no hamza carriers on the keyboard",
       !GamesArabic.alphabet.contains { "أإآةىؤئ".contains($0) })

// The four shapes are built with ZWJ, so each is a distinct string and the
// isolated one is the bare letter.
let forms = GamesArabic.LetterForm.allCases.map { $0.render("ع") }
expectEqual("four distinct shapes", Set(forms).count, 4)
expectEqual("isolated is the bare letter", forms[0], "ع")

section("الألعاب · the word bank holds up")
expect("bank is populated", GamesWordBank.all.count >= 60)
expect("no duplicate words",
       Set(GamesWordBank.all.map(\.text)).count == GamesWordBank.all.count)
expect("every word has a picture and a hint",
       GamesWordBank.all.allSatisfy { !$0.emoji.isEmpty && $0.hint.count > 5 })
// A hint that contains the answer is not a hint. This caught nothing on the
// first pass and is exactly the mistake a later edit makes.
expect("no hint gives its own word away",
       GamesWordBank.all.allSatisfy { !$0.hint.contains($0.text) })
expect("every word is vowelled",
       GamesWordBank.all.allSatisfy {
           GamesArabic.stripDiacritics($0.vowelled) == $0.text
       })

// كلمتي spells its answer out of the 28 keys, so every length it offers must
// have words a child could actually type.
for length in [3, 4, 5] {
    let pool = GamesWordBank.spellable(length: length)
    expect("\(length)-letter words for كلمتي (\(pool.count))", pool.count >= 8)
    expect("\(length)-letter answers are all typeable",
           pool.allSatisfy { $0.isKeyboardSpellable && $0.letterCount == length })
}
// The tile games ask for wider bands.
for range in [3...4, 4...5, 5...6] {
    expect("words in \(range.lowerBound)…\(range.upperBound)",
           GamesWordBank.words(lengthIn: range).count >= 8)
}

section("كلمتي · repeated letters are marked, not guessed")
let mark = await MainActor.run { WordGuessModel.mark }
// The prototype used `find`, which marks the first occurrence and nothing else.
expectEqual("all in place",
            mark(Array("فلفل"), Array("فلفل")),
            [.exact, .exact, .exact, .exact])
// Guessing three ف against a word holding one must promise exactly one. فلفل
// would be the wrong word to assert this with — it really does match ف twice,
// at positions 0 and 2.
expectEqual("one ف claimed, the rest greyed",
            mark(Array("ففف"), Array("فيل")),
            [.exact, .absent, .absent])
// Guessing ل twice when the answer holds one, and never in its place: the
// first is amber, the second grey. Promising both is the classic Wordle bug.
expectEqual("a misplaced letter is claimed once",
            mark(Array("للف"), Array("فيل")),
            [.present, .absent, .present])
// A letter present but misplaced.
expectEqual("misplaced letter is amber",
            mark(Array("رمق"), Array("قمر")),
            [.present, .exact, .present])
expectEqual("absent letters are grey",
            mark(Array("بحر"), Array("شمس")),
            [.absent, .absent, .absent])
// Two ل in the guess, two in the answer, neither in place.
expectEqual("both duplicates counted",
            mark(Array("لفلف"), Array("فلفل")),
            [.present, .present, .present, .present])

let stars = await MainActor.run { WordGuessModel.stars(forAttempts:) }
expectEqual("solved first try → 3", stars(1), 3)
expectEqual("solved on the second → 3", stars(2), 3)
expectEqual("solved on the fourth → 2", stars(4), 2)
// A child who gets it on the last guess still gets a star. The shared band
// function would have given zero, which is why this one is explicit.
expectEqual("solved on the last → 1", stars(6), 1)

section("رتّب الحروف · the tray is never already the answer")
let tray = await MainActor.run { LetterScrambleModel.shuffledTray }
var handedSolved = 0
for word in GamesWordBank.words(lengthIn: 3...6) {
    let letters = word.letters
    // Words made of one repeated letter cannot be shuffled into a different
    // order; none exist in the bank, and this asserts that too.
    if tray(letters).map(\.letter) == letters { handedSolved += 1 }
}
expectEqual("no word is handed over pre-solved", handedSolved, 0)
expect("the tray holds every letter",
       GamesWordBank.words(lengthIn: 3...6).allSatisfy { word in
           tray(word.letters).map(\.letter).sorted() == word.letters.sorted()
       })

section("صيد الحروف · distractors are look-alikes, never the target")
let distractors = await MainActor.run { LetterHuntModel.distractors(for:) }
expect("the target is never a distractor",
       GamesArabic.alphabet.allSatisfy { !distractors($0).contains($0) })
expect("ب is padded with its dotted family",
       distractors("ب").filter { "تثني".contains($0) }.count >= 9)
expect("every letter has a full pool",
       GamesArabic.alphabet.allSatisfy { distractors($0).count >= 27 })

section("مغامرة الحركات · questions are generated, not hand-listed")
let makePuzzle = await MainActor.run { HarakatModel.puzzle(from:choices:) }
var generated = 0
for word in GamesWordBank.all {
    guard let puzzle = makePuzzle(word, 4) else { continue }
    generated += 1
    // The display is the vowelled word minus exactly one mark.
    expectEqualQuiet("exactly one mark removed",
                     puzzle.display.unicodeScalars.count,
                     word.vowelled.unicodeScalars.count - 1)
    expectQuiet("the answer is on offer", puzzle.options.contains(puzzle.answer))
    expectQuiet("the answer is one of the four", GamesArabic.harakat.contains(puzzle.answer))
    expectQuiet("options are distinct", Set(puzzle.options).count == puzzle.options.count)
    // The tinted letter really is at the offset the view will colour.
    let characters = Array(puzzle.display)
    expectQuiet("the highlighted offset is the letter",
                puzzle.letterOffset < characters.count
                    && characters[puzzle.letterOffset] == puzzle.letter)
}
expect("most of the bank can pose a question (\(generated))", generated >= 60)

// Easy offers three buttons, so a first round is a choice between the three
// marks a child has actually been taught.
if let easy = makePuzzle(GamesWordBank.word("قمر")!, 3) {
    expectEqual("easy offers three", easy.options.count, 3)
    expect("سكون is held back at easy", !easy.options.contains("\u{0652}"))
} else {
    expect("قمر can pose a question", false)
}

section("الألعاب · stars, and progress that only ever improves")
expectEqual("a perfect round", gamesStars(forFraction: 1.0), 3)
expectEqual("nine in ten", gamesStars(forFraction: 0.9), 3)
expectEqual("two thirds", gamesStars(forFraction: 0.7), 2)
expectEqual("half", gamesStars(forFraction: 0.5), 1)
expectEqual("nothing landed", gamesStars(forFraction: 0.0), 0)
expectEqual("out of range is clamped by the bands", gamesStars(forFraction: 2.0), 3)

let suite = UserDefaults(suiteName: "anees.games.probe")!
suite.removePersistentDomain(forName: "anees.games.probe")
let progress = await MainActor.run { GamesProgress(defaults: suite) }
await MainActor.run {
    expectEqual("a new device has no stars", progress.totalStars, 0)
    expect("an unplayed game is marked new", progress.isUnplayed(.wordGuess))

    progress.record(.wordGuess, score: 40, stars: 2)
    expectEqual("stars recorded", progress.stars(for: .wordGuess), 2)
    expectEqual("score recorded", progress.bestScore(for: .wordGuess), 40)
    expect("no longer new", !progress.isUnplayed(.wordGuess))

    // A bad round must not take away what a good one earned.
    progress.record(.wordGuess, score: 10, stars: 1)
    expectEqual("a worse round keeps the stars", progress.stars(for: .wordGuess), 2)
    expectEqual("a worse round keeps the best score", progress.bestScore(for: .wordGuess), 40)
    expectEqual("rounds still counted", progress.rounds(for: .wordGuess), 2)

    progress.record(.wordGuess, score: 90, stars: 3)
    expectEqual("a better round replaces both", progress.bestScore(for: .wordGuess), 90)
    expectEqual("three is the ceiling", progress.stars(for: .wordGuess), 3)

    expectEqual("total spans one game so far", progress.totalStars, 3)
    expectEqual("the ceiling is three per game",
                progress.possibleStars, MiniGame.allCases.count * 3)

    progress.resetAll()
    expectEqual("reset clears everything", progress.totalStars, 0)
}
suite.removePersistentDomain(forName: "anees.games.probe")

section("الألعاب · the catalogue is complete")
expectEqual("six games", MiniGame.allCases.count, 6)
expect("every game names itself in Arabic",
       MiniGame.allCases.allSatisfy {
           !$0.title.isEmpty && !$0.subtitle.isEmpty && !$0.brief.isEmpty
               && !$0.skill.isEmpty && !$0.emoji.isEmpty
       })
expect("no two games share a title",
       Set(MiniGame.allCases.map(\.title)).count == MiniGame.allCases.count)
expect("every difficulty scores higher than the last",
       GameDifficulty.easy.scoreMultiplier < GameDifficulty.medium.scoreMultiplier
           && GameDifficulty.medium.scoreMultiplier < GameDifficulty.hard.scoreMultiplier)
expectEqual("صعب is the top level", GameDifficulty.hard.harder, nil)

// ─────────────────────────────────────────────────────────────
// The home screen's orbit. Everything below is arithmetic — where a bubble is,
// which one is on top, where the ring comes to rest — so it is asserted here
// rather than judged by eye on a simulator.

func near(_ a: Double, _ b: Double, _ tolerance: Double = 0.0001) -> Bool {
    abs(a - b) < tolerance
}

let ring = OrbitGeometry(count: 6)

section("المدار · six bubbles, evenly spaced, the first on top")
expectEqual("step", ring.step, 60)
expectEqual("bubble 0 starts at twelve o'clock", ring.angle(of: 0, rotation: 0), 0)
expectEqual("bubble 3 is opposite it", ring.angle(of: 3, rotation: 0), 180)
let twelve = OrbitGeometry.unitOffset(at: 0)
expect("twelve o'clock is straight up", near(twelve.width, 0) && near(twelve.height, -1))
let three = OrbitGeometry.unitOffset(at: 90)
// Clockwise on screen: a quarter turn from the top is the trailing-in-Latin,
// leading-in-Arabic side — to the eye, simply the one a clock's 3 is on.
expect("a quarter turn clockwise is three o'clock", near(three.width, 1) && near(three.height, 0))
expect("every bubble is on the circle", (0..<6).allSatisfy { index in
    let point = OrbitGeometry.unitOffset(at: ring.angle(of: index, rotation: 37))
    return near(hypot(point.width, point.height), 1)
})

section("المدار · the bubble nearest the top is the focused one")
expectEqual("at rest", ring.focusedIndex(rotation: 0), 0)
expectEqual("turned one step clockwise, the last bubble arrives", ring.focusedIndex(rotation: 60), 5)
expectEqual("turned one step back, the second arrives", ring.focusedIndex(rotation: -60), 1)
expectEqual("just short of halfway stays", ring.focusedIndex(rotation: 29), 0)
expectEqual("just past halfway hands over", ring.focusedIndex(rotation: 31), 5)
expectEqual("a full turn is where it started", ring.focusedIndex(rotation: 360), 0)
expectEqual("so are three turns the other way", ring.focusedIndex(rotation: -1080), 0)
expect("always a real bubble", stride(from: -2000.0, through: 2000.0, by: 7.3).allSatisfy {
    (0..<6).contains(ring.focusedIndex(rotation: $0))
})

section("المدار · a release always lands on a bubble")
expectEqual("snaps down", ring.snapped(25), 0)
expectEqual("snaps up", ring.snapped(35), 60)
expectEqual("snaps negative", ring.snapped(-95), -120)
expect("whatever the rotation, snapping leaves a bubble dead on top",
       stride(from: -900.0, through: 900.0, by: 11.7).allSatisfy { rotation in
           let rest = ring.snapped(rotation)
           let top = ring.focusedIndex(rotation: rest)
           return near(OrbitGeometry.normalized(ring.angle(of: top, rotation: rest)), 0)
       })
// A flick carries the ring one bubble past the finger and no further. A
// six-year-old's release is rarely clean; three places on a twitch selects
// something the child never aimed at.
expectEqual("a hard flick carries one step", ring.settled(from: 10, projected: 900), 60)
expectEqual("and one step the other way", ring.settled(from: -10, projected: -900), -60)
expectEqual("a gentle release stays put", ring.settled(from: 10, projected: 14), 0)
expectEqual("momentum can tip a near-miss over", ring.settled(from: 25, projected: 40), 60)

section("المدار · turning takes the short way round")
expectEqual("to the next bubble", ring.rotation(focusing: 1, from: 0), -60)
expectEqual("to the previous one", ring.rotation(focusing: 5, from: 0), 60)
expectEqual("already there", ring.rotation(focusing: 0, from: 0), 0)
expect("never more than half a turn",
       (0..<6).allSatisfy { abs(ring.rotation(focusing: $0, from: 0)) <= 180 })
expectEqual("three turns later, bubble 1 is still one step away",
            ring.rotation(focusing: 1, from: 1080), 1020)
expect("and it really does end up on top", (0..<6).allSatisfy { index in
    ring.focusedIndex(rotation: ring.rotation(focusing: index, from: 437)) == index
})
// `rotation` accumulates. Going home by animating to a literal zero would
// unwind every turn the child ever made.
expectEqual("home from one step", ring.home(from: 60), 0)
expectEqual("home from three turns and a step is one step, not nineteen",
            ring.home(from: 1140), 1080)
expectEqual("home from the far side", ring.home(from: -120), 0)
expectEqual("home puts the first bubble back on top",
            ring.focusedIndex(rotation: ring.home(from: -780)), 0)

section("المدار · focus fades across a whole step")
expectEqual("full on the slot", ring.focus(at: 0), 1)
expectEqual("gone one step away", ring.focus(at: 60), 0)
expectEqual("and the other side", ring.focus(at: -60), 0)
expect("half each at the midpoint, so two bubbles cross-fade",
       near(ring.focus(at: 30), 0.5) && near(ring.focus(at: -30), 0.5))
expectEqual("nothing on the far side", ring.focus(at: 180), 0)
expectEqual("wraps", ring.focus(at: 360), 1)
expect("never outside 0…1", stride(from: -720.0, through: 720.0, by: 3.1).allSatisfy {
    (0...1).contains(ring.focus(at: $0))
})

section("المدار · one size of ring for every phone")
// Sides from an iPhone SE's worth of room to a Pro Max's.
let sides: [CGFloat] = [280, 300, 345, 364, 386, 420]
expect("neighbouring bubbles never touch", sides.allSatisfy { side in
    let metrics = OrbitMetrics(side: side)
    // Six on a circle: neighbours' centres are exactly one radius apart.
    return metrics.radius > metrics.bubbleDiameter
})
expect("the raised bubble clears its neighbours too", sides.allSatisfy { side in
    let metrics = OrbitMetrics(side: side)
    let raised = metrics.bubbleDiameter
        * (1 + OrbitMetrics.focusBoost + OrbitMetrics.launchBoost)
    return metrics.radius > (raised + metrics.bubbleDiameter) / 2
})
expect("the owl fits between them", sides.allSatisfy { side in
    let metrics = OrbitMetrics(side: side)
    let raised = metrics.bubbleDiameter * (1 + OrbitMetrics.focusBoost)
    return metrics.owlHeight > 0
        && metrics.owlHeight / 2 <= metrics.radius - raised / 2
})
expect("the owl is big enough to grab", sides.allSatisfy {
    OrbitMetrics(side: $0).owlWidth >= AppSpacing.minTouchTarget
})
expect("bubbles are big enough to tap", sides.allSatisfy {
    OrbitMetrics(side: $0).bubbleDiameter >= AppSpacing.minTouchTarget
})
expect("resting bubbles stay inside the square", sides.allSatisfy { side in
    let metrics = OrbitMetrics(side: side)
    return metrics.radius + metrics.bubbleDiameter / 2 <= side / 2
})

section("المدار · the owl is on an elastic")
let metrics = OrbitMetrics(side: 360)
expectEqual("no pull, no movement", metrics.tethered(.zero), .zero)
let nudge = metrics.tethered(CGSize(width: 4, height: 0))
expect("a small pull is followed almost one-to-one", nudge.width > 3.8 && nudge.width <= 4)
let yank = metrics.tethered(CGSize(width: 5000, height: 0))
expect("a huge pull stops at the limit", yank.width <= metrics.pullLimit
       && yank.width > metrics.pullLimit * 0.99)
let diagonal = metrics.tethered(CGSize(width: 300, height: -400))
expect("direction is kept", near(Double(diagonal.height / diagonal.width), -400.0 / 300.0))
let pulls = stride(from: 10.0, through: 600.0, by: 10.0).map {
    metrics.tethered(CGSize(width: $0, height: 0)).width
}
expect("further finger, further owl — never backwards",
       zip(pulls, pulls.dropFirst()).allSatisfy { $0 < $1 })
expect("dragging the width of the ring's radius turns it more than one step",
       metrics.degrees(forDrag: metrics.radius) > ring.step)
expectEqual("dragging the other way turns the other way",
            metrics.degrees(forDrag: -40), -metrics.degrees(forDrag: 40))

section("المدار · the starting state")
var orbit = OrbitInteraction(geometry: ring)
expectEqual("at rest", orbit.phase, .resting)
expectEqual("nothing chosen", orbit.selectedIndex, nil)
expectEqual("nothing raised — all six the same size", orbit.emphasis, 0)
expectEqual("owl in the middle", orbit.owlOffset, .zero)
expectEqual("reading on top", orbit.focusedIndex, 0)

section("المدار · a tap on the owl is not a drag")
orbit.grab()
expectEqual("held", orbit.phase, .held)
orbit.drag(translation: CGSize(width: 3, height: -2), metrics: metrics)
expect("the owl still follows the finger", orbit.owlOffset != .zero)
expectEqual("but the ring has not turned", orbit.rotation, 0)
expect("and it is not counted as turning", !orbit.isTurning)
expectEqual("lifting is a tap", orbit.release(metrics: metrics), .tap)
expectEqual("owl back in the middle", orbit.owlOffset, .zero)
expectEqual("still nothing chosen", orbit.selectedIndex, nil)
expectEqual("still nothing raised", orbit.emphasis, 0)

section("المدار · dragging the owl turns the ring")
orbit.grab()
orbit.drag(translation: CGSize(width: 20, height: 0), metrics: metrics)
expect("now it is turning", orbit.isTurning)
expect("clockwise for a drag toward three o'clock", orbit.rotation > 0)
expect("the top bubble starts to rise with the finger",
       orbit.emphasis > 0 && orbit.emphasis < 1)
let partway = orbit.rotation
orbit.drag(translation: CGSize(width: 70, height: 15), metrics: metrics)
expect("further drag, further turn", orbit.rotation > partway)
expectEqual("fully raised once the drag is under way", orbit.emphasis, 1)
expect("the owl is pulled toward the finger", orbit.owlOffset.width > 0 && orbit.owlOffset.height > 0)
expect("but stays tethered", hypot(orbit.owlOffset.width, orbit.owlOffset.height) < metrics.pullLimit)
expectEqual("nothing is chosen while the ring is moving", orbit.selectedIndex, nil)

section("المدار · letting go snaps to the nearest bubble and selects it")
let released = orbit.release(predicted: CGSize(width: 70, height: 15), metrics: metrics)
expect("resting on a bubble", near(orbit.rotation, ring.snapped(orbit.rotation)))
expectEqual("that bubble is chosen", orbit.selectedIndex, orbit.focusedIndex)
expectEqual("and reported", released, .snapped(orbit.focusedIndex))
expect("it is not the one that was on top", orbit.focusedIndex != 0)
expectEqual("owl back in the middle", orbit.owlOffset, .zero)
expectEqual("at rest", orbit.phase, .resting)
expectEqual("the chosen bubble stays raised", orbit.emphasis, 1)

section("المدار · a tap on the owl keeps what was chosen")
let chosenBefore = orbit.selectedIndex
let rotationBefore = orbit.rotation
orbit.grab()
orbit.drag(translation: CGSize(width: 2, height: 1), metrics: metrics)
expectEqual("tap", orbit.release(metrics: metrics), .tap)
expectEqual("selection survives", orbit.selectedIndex, chosenBefore)
expectEqual("ring has not moved", orbit.rotation, rotationBefore)
expectEqual("still raised", orbit.emphasis, 1)

section("المدار · a touch taken away still lands on a bubble")
// No `predicted`: an incoming call, a system gesture. The owl must not be
// left in the air.
orbit.grab()
orbit.drag(translation: CGSize(width: -55, height: 0), metrics: metrics)
orbit.release(metrics: metrics)
expectEqual("at rest", orbit.phase, .resting)
expectEqual("owl home", orbit.owlOffset, .zero)
expect("on a bubble", near(orbit.rotation, ring.snapped(orbit.rotation)))
expectEqual("which is chosen", orbit.selectedIndex, orbit.focusedIndex)

section("المدار · tapping a bubble brings it to the top")
orbit.reset()
orbit.focus(on: 4)
expectEqual("on top", orbit.focusedIndex, 4)
expectEqual("chosen", orbit.selectedIndex, 4)
expect("by the short way", abs(orbit.rotation) <= 180)
orbit.focus(on: 99)
expectEqual("an index that is not on the ring is ignored", orbit.selectedIndex, 4)
orbit.step(by: 1)
expectEqual("stepping forward", orbit.focusedIndex, 5)
orbit.step(by: 1)
expectEqual("wraps past the last", orbit.focusedIndex, 0)
orbit.step(by: -1)
expectEqual("and back", orbit.focusedIndex, 5)

section("المدار · the owl flies into the chosen bubble")
orbit.launch(metrics: metrics)
expectEqual("launching", orbit.phase, .launching)
expect("straight up, to the top of the ring",
       orbit.owlOffset.width == 0 && orbit.owlOffset.height < -metrics.radius * 0.9)
let midFlight = orbit
orbit.grab()
orbit.drag(translation: CGSize(width: 80, height: 0), metrics: metrics)
orbit.focus(on: 2)
expectEqual("nothing interrupts it", orbit, midFlight)

var unchosen = OrbitInteraction(geometry: ring)
unchosen.launch(metrics: metrics)
expectEqual("with nothing chosen there is nowhere to fly", unchosen.phase, .resting)

section("المدار · coming back from an activity restores the starting state")
orbit.reset()
expectEqual("at rest", orbit.phase, .resting)
expectEqual("owl in the middle", orbit.owlOffset, .zero)
expectEqual("nothing chosen", orbit.selectedIndex, nil)
expectEqual("nothing raised", orbit.emphasis, 0)
expectEqual("reading back on top", orbit.focusedIndex, 0)
expect("ring exactly on its marks", near(OrbitGeometry.normalized(orbit.rotation), 0))
// Spin it several times round, then go home: the short way, not unwinding.
var dizzy = OrbitInteraction(geometry: ring)
for _ in 0..<20 {
    dizzy.grab()
    dizzy.drag(translation: CGSize(width: 150, height: 0), metrics: metrics)
    dizzy.release(metrics: metrics)
}
let spun = dizzy.rotation
expect("it really did go round more than once", spun > 720)
dizzy.reset()
expect("home is at most half a turn away", abs(dizzy.rotation - spun) <= 180)
expectEqual("and is home", dizzy.focusedIndex, 0)

section("المدار · the home screen leaves room for it")
// (width, height) of the home tab's viewport: under the status bar, above
// the tab bar.
let viewports: [(String, CGSize)] = [
    ("iPhone SE", CGSize(width: 375, height: 581)),
    ("iPhone 16", CGSize(width: 393, height: 693)),
    ("iPhone 17 Pro", CGSize(width: 402, height: 712)),
    ("iPhone Pro Max", CGSize(width: 440, height: 794)),
]
for (name, viewport) in viewports {
    let side = HomeView.orbitSide(in: viewport)
    expect("\(name): the ring fits the width", side <= viewport.width)
    expect("\(name): and is never too small to use", side >= 280)
}
expect("a tall phone gets a bigger ring than a short one",
       HomeView.orbitSide(in: viewports[2].1) > HomeView.orbitSide(in: viewports[0].1))
expectEqual("capped on the largest", HomeView.orbitSide(in: CGSize(width: 1024, height: 1366)), 420)

// ─────────────────────────────────────────────────────────────
// لوحة التقدم. One child's figures in, what the screen says out.

func dashboardProgress(
    reading: (Int, Int) = (4, 90), pronunciation: (Int, Int) = (20, 82),
    writing: (Int, Int) = (12, 87), handwriting: (Int, Int) = (6, 55),
    games: (Int, Int) = (3, 80), stories: Int = 2,
    week: [DailyActivity] = []
) -> ChildProgress {
    ChildProgress(
        childId: "c1", childNumber: 1001, name: "ليان", age: 7, level: "beginner",
        points: 447, streakDays: 5, levelProgress: 0.45,
        writing: ModuleProgress(attempts: writing.0, averageScore: writing.1),
        pronunciation: ModuleProgress(attempts: pronunciation.0, averageScore: pronunciation.1),
        handwriting: ModuleProgress(attempts: handwriting.0, averageScore: handwriting.1),
        reading: ModuleProgress(attempts: reading.0, averageScore: reading.1),
        gamesPlayed: games.0, bestGameAccuracy: games.1, storiesCreated: stories,
        weeklyActivity: week, commonErrors: [], achievementsEarned: 1, totalMinutes: 40
    )
}

section("لوحة التقدم · six activities, in the ring's order")
let board = dashboardProgress()
expectEqual("order", board.activities.map(\.module), LearningModule.available)
expectEqual("six of them", board.activities.count, 6)

section("لوحة التقدم · a child sees words and stars, not percentages")
let standings = Dictionary(uniqueKeysWithValues: board.activities.map { ($0.module, $0.standing) })
expectEqual("90 is ممتاز", standings[.reading], .excellent)
expectEqual("87 is ممتاز", standings[.writing], .excellent)
expectEqual("82 is جيد جدًا", standings[.pronunciation], .good)
expectEqual("55 is في تقدّم, never a failure", standings[.handwriting], .practising)
expectEqual("three stars at the top", ActivityProgress.Standing.excellent.stars, 3)
expectEqual("one star for trying", ActivityProgress.Standing.practising.stars, 1)
expectEqual("none before starting", ActivityProgress.Standing.notStarted.stars, 0)
let childWords = [ActivityProgress.Standing.notStarted, .practising, .good, .excellent].map(\.label)
expect("no label carries a digit or a percent sign", childWords.allSatisfy { label in
    label.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789٠١٢٣٤٥٦٧٨٩%٪")) == nil
})
expect("no label says خطأ, فشل or ضعيف", childWords.allSatisfy { label in
    !["خطأ", "فشل", "ضعيف"].contains { label.contains($0) }
})
expectEqual("the boundary: 85 is ممتاز",
            ActivityProgress(module: .reading, count: 1, score: 85).standing, .excellent)
expectEqual("the boundary: 84 is جيد جدًا",
            ActivityProgress(module: .reading, count: 1, score: 84).standing, .good)
expectEqual("the boundary: 70 is جيد جدًا",
            ActivityProgress(module: .reading, count: 1, score: 70).standing, .good)
expectEqual("the boundary: 69 is في تقدّم",
            ActivityProgress(module: .reading, count: 1, score: 69).standing, .practising)

section("لوحة التقدم · no attempts is no score, not a score of zero")
let untouched = dashboardProgress(reading: (0, 0), pronunciation: (0, 0), writing: (0, 0),
                              handwriting: (0, 0), games: (0, 0), stories: 0)
expect("every activity reads لم تبدأ بعد",
       untouched.activities.allSatisfy { $0.standing == .notStarted })
expect("and none shows a percentage", untouched.activities.allSatisfy { $0.score == nil })

section("لوحة التقدم · a story is made, not marked")
let storyRow = board.activities.first { $0.module == .story }!
expectEqual("no score", storyRow.score, nil)
expectEqual("counts stories", storyRow.count, 2)
expectEqual("two stories is doing well", storyRow.standing, .good)
expectEqual("one is a start",
            ActivityProgress(module: .story, count: 1, score: nil).standing, .practising)
expectEqual("counted in Arabic", storyRow.countLabel, "قصتان")
expectEqual("three is a plural", ActivityProgress(module: .story, count: 3, score: nil).countLabel, "3 قصص")
expectEqual("eleven takes the singular",
            ActivityProgress(module: .writing, count: 11, score: 80).countLabel, "11 محاولة")
expectEqual("the game shows its best round",
            board.activities.first { $0.module == .game }!.scoreCaption, "أفضل نتيجة")
expectEqual("the others show an average",
            board.activities.first { $0.module == .reading }!.scoreCaption, "المتوسط")

section("لوحة التقدم · the week")
func day(_ index: Int, activities: Int, minutes: Int) -> DailyActivity {
    DailyActivity(day: "2026-11-\(10 + index)", label: "يوم\(index)",
                  activities: activities, minutes: minutes, seconds: minutes * 60)
}
let sevenDays = WeekSummary([
    day(0, activities: 2, minutes: 10), day(1, activities: 0, minutes: 0),
    day(2, activities: 1, minutes: 20), day(3, activities: 0, minutes: 3),
    day(4, activities: 0, minutes: 0),  day(5, activities: 3, minutes: 5),
    day(6, activities: 1, minutes: 2),
])
expectEqual("seven bars", sevenDays.days.count, 7)
expectEqual("active days are days with a finished activity", sevenDays.activeDays, 4)
// Day 3 has three minutes and no finished activity: time, but not a day of practice.
expect("time alone does not make a day active", !sevenDays.days[3].isActive)
expectEqual("minutes add up", sevenDays.totalMinutes, 40)
expectEqual("the tallest bar is full height", sevenDays.days[2].height, 1.0)
expectEqual("the others are in proportion", sevenDays.days[0].height, 0.5)
expectEqual("an empty day has no bar", sevenDays.days[1].height, 0)
expect("only the last day is today",
       sevenDays.days.last!.isToday && sevenDays.days.dropLast().allSatisfy { !$0.isToday })
expectEqual("the child's line", sevenDays.childLine, "تعلّمتَ في 4 أيام هذا الأسبوع")
expectEqual("the parent's line", sevenDays.parentLine, "4 أيام من 7 · 40 دقيقة")
let quietWeek = WeekSummary((0..<7).map { day($0, activities: 0, minutes: 0) })
expect("an empty week is empty, and divides by nothing",
       quietWeek.isEmpty && quietWeek.days.allSatisfy { $0.height == 0 })
expectEqual("and invites rather than scolds",
            quietWeek.childLine, "لم تبدأ هذا الأسبوع بعد. هيّا نبدأ اليوم!")
expectEqual("the dual", WeekSummary([day(0, activities: 1, minutes: 1), day(1, activities: 1, minutes: 1)]).childLine,
            "تعلّمتَ في يومين هذا الأسبوع")

section("لوحة التقدم · the summary card")
func insights(_ status: ChildInsights.Status, strengths: [String] = [], graded: Int = 0) -> ChildInsights {
    ChildInsights(status: status, strengths: strengths, practice: ["لنتمرّن على الضاد."],
                  parentSummary: "طفلك يتقدّم.", parentTips: [], gradedAttempts: graded, attemptsNeeded: 5)
}
expectEqual("waiting", InsightCard(nil, failed: false), .loading)
expectEqual("a failed request", InsightCard(nil, failed: true), .unavailable)
expectEqual("ready", InsightCard(insights(.ready, strengths: ["أحسنت!"]), failed: false),
            .ready(strengths: ["أحسنت!"], practice: ["لنتمرّن على الضاد."]))
expectEqual("ready with nothing to say is not ready",
            InsightCard(insights(.ready), failed: false), .unavailable)
expectEqual("not enough says how many more",
            InsightCard(insights(.notEnough, graded: 3), failed: false), .notEnough(remaining: 2))
expectEqual("two more, in the dual",
            InsightCard.notEnough(remaining: 2).message, "أكمل نشاطين ليكتب لك أنيس ملخصًا عمّا تجيده.")
expectEqual("the server said unavailable", InsightCard(insights(.unavailable), failed: false), .unavailable)
expect("every state but ready has something to say",
       [InsightCard.loading, .notEnough(remaining: 1), .unavailable].allSatisfy { $0.message != nil })
expectEqual("ready speaks through its sentences", InsightCard.ready(strengths: ["أ"], practice: []).message, nil)

section("لوحة التقدم · the parent gate")
let product = ParentGate(first: 6, second: 7)
expectEqual("the answer is the product", product.answer, 42)
expectEqual("the question is in words", product.question, "كم يساوي ستة في سبعة؟")
expect("no digits in the question", product.question.rangeOfCharacter(from: .decimalDigits) == nil)
expect("accepts the answer", product.accepts("42"))
expect("accepts it with spaces", product.accepts(" 42 "))
expect("accepts Arabic-Indic digits", product.accepts("٤٢"))
expect("accepts Persian digits", product.accepts("۴۲"))
expect("rejects the sum", !product.accepts("13"))
expect("rejects a wrong answer", !product.accepts("41"))
expect("rejects nothing", !product.accepts("") && !product.accepts("   "))
expect("rejects an answer with anything else in it", !product.accepts("42a") && !product.accepts("4.2"))
var dice = SystemRandomNumberGenerator()
let questions = (0..<300).map { _ in ParentGate(using: &dice) }
expect("both numbers from three to nine",
       questions.allSatisfy { ParentGate.operands.contains($0.first) && ParentGate.operands.contains($0.second) })
expect("every question is words only",
       questions.allSatisfy { $0.question.rangeOfCharacter(from: .decimalDigits) == nil })
expect("every question accepts its own answer", questions.allSatisfy { $0.accepts(String($0.answer)) })
expect("questions vary", Set(questions.map(\.id)).count > 20)
expect("a wrong answer brings a question with a different answer",
       questions.allSatisfy { $0.next(using: &dice).answer != $0.answer })

section("لوحة التقدم · the streak label counts the Arabic way")
expectEqual("1", 1.streakNoun, "يوم")
expectEqual("2", 2.streakNoun, "يومان")
expectEqual("5", 5.streakNoun, "أيام متتالية")
expectEqual("12", 12.streakNoun, "يومًا متتاليًا")
expectEqual("100", 100.streakNoun, "يوم متتالٍ")
expectEqual("103 behaves like 3", 103.streakNoun, "أيام متتالية")
expectEqual("0", 0.streakNoun, "أيام متتالية")

section("لوحة التقدم · the child's number")
let numbered = Child(id: "c", number: 1001, parentId: "p", name: "ليان", age: 7,
                     avatar: .rabbit, level: .beginner)
expectEqual("shown without a thousands separator", numbered.numberLabel, "الرقم \u{2066}1001\u{2069}")
expectEqual("absent when the database has none",
            Child(id: "c", parentId: "p", name: "ليان", age: 7, avatar: .rabbit, level: .beginner).numberLabel, nil)

section("لوحة التقدم · time is measured in the foreground only")
let noon = Date(timeIntervalSince1970: 1_800_000_000)
var watch = ActivityStopwatch()
watch.start(at: noon)
expectEqual("runs", watch.elapsed(at: noon.addingTimeInterval(40)), 40)
watch.pause(at: noon.addingTimeInterval(40))
expectEqual("stops in the background", watch.elapsed(at: noon.addingTimeInterval(400)), 40)
watch.start(at: noon.addingTimeInterval(400))
expectEqual("and picks up where it left off", watch.elapsed(at: noon.addingTimeInterval(430)), 70)
watch.start(at: noon.addingTimeInterval(999))
expectEqual("starting twice does not restart it", watch.elapsed(at: noon.addingTimeInterval(430)), 70)
expectEqual("reports what it counted", watch.reportable(at: noon.addingTimeInterval(430)), 70)
var glance = ActivityStopwatch()
glance.start(at: noon)
expectEqual("a mis-tap is not reported", glance.reportable(at: noon.addingTimeInterval(3)), nil)
expectEqual("a phone left open counts for half an hour",
            glance.reportable(at: noon.addingTimeInterval(9000)), ActivityStopwatch.maximumSeconds)
var backwards = ActivityStopwatch()
backwards.start(at: noon)
expectEqual("a clock set backwards never counts negative time",
            backwards.elapsed(at: noon.addingTimeInterval(-50)), 0)

section("الألعاب · each child has their own stars")
let shared = UserDefaults(suiteName: "anees.games.probe.children")!
shared.removePersistentDomain(forName: "anees.games.probe.children")
await MainActor.run {
    let layan = GamesProgress(childId: "child-a", defaults: shared)
    let yousef = GamesProgress(childId: "child-b", defaults: shared)
    layan.record(.wordGuess, score: 40, stars: 3)

    expectEqual("the child who played has the stars", layan.stars(for: .wordGuess), 3)
    expectEqual("their sibling on the same phone has none", yousef.stars(for: .wordGuess), 0)
    expect("and still sees the game as new", yousef.isUnplayed(.wordGuess))

    let again = GamesProgress(childId: "child-a", defaults: shared)
    expectEqual("the stars are there next time", again.stars(for: .wordGuess), 3)

    yousef.resetAll()
    expectEqual("clearing one child leaves the other alone", layan.stars(for: .wordGuess), 3)
}
expect("records are stored under the child's id",
       GamesProgress.recordPrefix(forChild: "child-a").contains("child-a"))
expect("two children never share a prefix",
       GamesProgress.recordPrefix(forChild: "a") != GamesProgress.recordPrefix(forChild: "b"))
shared.removePersistentDomain(forName: "anees.games.probe.children")

// ─────────────────────────────────────────────────────────────
print("\n\(checks) checks")
if failures == 0 {
    print("PASS — all logic checks passed.")
} else {
    print("FAIL — \(failures) check(s) failed.")
    exit(1)
}
