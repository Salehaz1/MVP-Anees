import Foundation

/// Build-time configuration, injected into Info.plist from
/// `ios/Config/Debug.xcconfig` / `Release.xcconfig`, which read the cloud values
/// from `ios/Config/Secrets.xcconfig` (gitignored — copy the `.example` to
/// create it).
enum AppConfig {

    /// Which backend this build talks to.
    enum Environment: String {
        /// The Supabase project and deployed API from `Secrets.xcconfig`.
        case cloud
        /// The Supabase stack and FastAPI running on the developer's Mac
        /// (`scripts/db-up.sh`, `scripts/dev.sh`), over plain HTTP.
        case local
    }

    /// Set by `APP_ENV` in `ios/Config/Local.xcconfig`.
    ///
    /// Release builds never read that file, and the `local` branch is compiled
    /// out of them, so a shipped app cannot point at a development machine.
    static let environment: Environment = {
        #if DEBUG
        if string(for: "APP_ENV") == Environment.local.rawValue { return .local }
        #endif
        return .cloud
    }()

    /// The local stack serves plain HTTP; everything else is HTTPS.
    private static var isLocal: Bool {
        #if DEBUG
        return environment == .local
        #else
        return false
        #endif
    }

    /// The Supabase project's base URL.
    ///
    /// The host is stored without a scheme because xcconfig treats `//` as the
    /// start of a comment, so a literal `https://…` silently truncates to
    /// `https:`. Rebuilding the URL here is less surprising than the usual
    /// `https:/$()/host` escape hatch.
    static let supabaseURL: URL = {
        let scheme = isLocal ? "http" : "https"
        guard let host = string(for: "SUPABASE_HOST"), !host.isEmpty,
              !host.hasPrefix(":"), !host.hasPrefix("$("),
              let url = URL(string: "\(scheme)://\(host)") else {
            fatalError(
                """
                SUPABASE_HOST is missing or malformed.

                Create ios/Config/Secrets.xcconfig:
                    cp ios/Config/Secrets.example.xcconfig ios/Config/Secrets.xcconfig
                then fill in the project host and publishable key.

                With APP_ENV = local, run ./scripts/db-up.sh to write
                ios/Config/Local.xcconfig (LOCAL_DEV_HOST), then rebuild.
                """
            )
        }
        return url
    }()

    /// The publishable (anon) key.
    ///
    /// Safe to ship inside the app: it grants nothing by itself. Every table is
    /// behind Row Level Security and the `anon` role the key maps to is granted
    /// no access at all — verified by `scripts/verify-sql.sh`. It authorises
    /// *reaching* the API, not reading data.
    static let supabaseAnonKey: String = {
        guard let key = string(for: "SUPABASE_ANON_KEY"), !key.isEmpty,
              !key.hasPrefix("$(") else {
            fatalError(
                """
                SUPABASE_ANON_KEY is missing.

                Create ios/Config/Secrets.xcconfig:
                    cp ios/Config/Secrets.example.xcconfig ios/Config/Secrets.xcconfig

                With APP_ENV = local, run ./scripts/db-up.sh to write
                LOCAL_SUPABASE_ANON_KEY into ios/Config/Local.xcconfig.
                """
            )
        }
        return key
    }()

    /// Base URL of the Anees FastAPI backend.
    ///
    /// Stored as a host without a scheme for the same reason as
    /// `SUPABASE_HOST`: xcconfig treats `//` as the start of a comment and
    /// silently truncates `https://…` to `https:`.
    ///
    /// Defaults to the simulator's loopback so a developer running
    /// `uvicorn app.main:app` locally needs no configuration at all. A device
    /// build must set `API_HOST` — or, with `APP_ENV = local`, `LOCAL_DEV_HOST`
    /// in `Local.xcconfig` — because `localhost` on an iPhone is the iPhone.
    static let apiBaseURL: URL = {
        let host = string(for: "API_HOST") ?? ""
        if host.isEmpty || host.hasPrefix("$(") || host.hasPrefix(":") {
            return URL(string: "http://127.0.0.1:8000")!
        }
        let scheme = isLocal || host.hasPrefix("127.0.0.1") || host.hasPrefix("localhost")
            ? "http" : "https"
        guard let url = URL(string: "\(scheme)://\(host)") else {
            fatalError("API_HOST is malformed: \(host)")
        }
        return url
    }()

    /// Set to true to run against `MockAuthService` instead of Supabase.
    /// DEBUG-only so a release build can never accidentally ship on mock data.
    static var usesMockBackend: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["ANEES_USE_MOCK"] == "1"
        #else
        return false
        #endif
    }

    private static func string(for key: String) -> String? {
        Bundle.main.object(forInfoDictionaryKey: key) as? String
    }
}
