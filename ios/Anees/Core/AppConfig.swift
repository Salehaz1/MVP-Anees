import Foundation

/// Build-time configuration, injected into Info.plist from
/// `ios/Config/Secrets.xcconfig` (gitignored — copy the `.example` to create it).
enum AppConfig {

    /// The Supabase project's base URL.
    ///
    /// The host is stored without a scheme because xcconfig treats `//` as the
    /// start of a comment, so a literal `https://…` silently truncates to
    /// `https:`. Rebuilding the URL here is less surprising than the usual
    /// `https:/$()/host` escape hatch.
    static let supabaseURL: URL = {
        guard let host = string(for: "SUPABASE_HOST"), !host.isEmpty,
              let url = URL(string: "https://\(host)") else {
            fatalError(
                """
                SUPABASE_HOST is missing or malformed.

                Create ios/Config/Secrets.xcconfig:
                    cp ios/Config/Secrets.example.xcconfig ios/Config/Secrets.xcconfig
                then fill in the project host and publishable key.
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
                """
            )
        }
        return key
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
