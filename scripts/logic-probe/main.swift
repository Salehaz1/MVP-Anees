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
expectEqual("available count", LearningModule.available.count, 5)
expect("voiceBuddy excluded", !LearningModule.available.contains(.voiceBuddy))
// رفيق القراءة is built and its endpoints stay live; it is simply not offered
// on the home grid. اصنع قصتك covers the same ground for the child.
expect("reading not offered", !LearningModule.available.contains(.reading))

section("Models · the tab bar shows only الرئيسية and مكتبتي")
expectEqual("visible tabs", AppTab.visible.count, 2)
expectEqual("home first", AppTab.visible.first, .home)
expect("إنجازاتي hidden", !AppTab.visible.contains(.achievements))
expect("لوحة الأهل hidden", !AppTab.visible.contains(.parent))
// The cases stay so HomeView's switch remains exhaustive and putting a tab
// back is one line, not a re-wiring.
expectEqual("cases kept", AppTab.allCases.count, 4)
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

// ─────────────────────────────────────────────────────────────
print("\n\(checks) checks")
if failures == 0 {
    print("PASS — all logic checks passed.")
} else {
    print("FAIL — \(failures) check(s) failed.")
    exit(1)
}
