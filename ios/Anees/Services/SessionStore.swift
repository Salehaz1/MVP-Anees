import Foundation
import Security

/// Persists the authenticated session across launches.
protocol SessionStore: Sendable {
    func load() -> AuthSession?
    func save(_ session: AuthSession) throws
    func clear() throws
}

/// Keychain-backed session storage.
///
/// The session holds bearer tokens, so it goes in the Keychain rather than
/// `UserDefaults` — a plist is readable from a device backup, and this is a
/// children's app where the account belongs to a parent.
///
/// `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` keeps the item available to
/// background refresh after the first unlock, while `ThisDeviceOnly` stops it
/// syncing into iCloud Keychain or restoring onto a different device.
struct KeychainSessionStore: SessionStore {
    private let service: String
    private let account = "session"

    init(service: String = "app.anees.session") {
        self.service = service
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    func load() -> AuthSession? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else {
            return nil
        }
        return try? JSONDecoder.anees.decode(AuthSession.self, from: data)
    }

    func save(_ session: AuthSession) throws {
        let data = try JSONEncoder.anees.encode(session)

        // Update in place if present; the Keychain has no upsert.
        let updateStatus = SecItemUpdate(
            baseQuery as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        )
        if updateStatus == errSecSuccess { return }

        guard updateStatus == errSecItemNotFound else {
            throw KeychainError.unexpected(updateStatus)
        }

        var insert = baseQuery
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let addStatus = SecItemAdd(insert as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainError.unexpected(addStatus)
        }
    }

    func clear() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        // Deleting something that was never there is the desired end state.
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpected(status)
        }
    }
}

enum KeychainError: LocalizedError {
    case unexpected(OSStatus)

    var errorDescription: String? {
        switch self {
        case .unexpected(let status):
            return "Keychain error \(status)"
        }
    }
}

/// In-memory store for tests and previews.
final class InMemorySessionStore: SessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: AuthSession?

    init(initial: AuthSession? = nil) {
        self.stored = initial
    }

    func load() -> AuthSession? {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    func save(_ session: AuthSession) throws {
        lock.lock(); defer { lock.unlock() }
        stored = session
    }

    func clear() throws {
        lock.lock(); defer { lock.unlock() }
        stored = nil
    }
}

// MARK: - Coding

extension JSONEncoder {
    /// Shared encoder. ISO-8601 dates so the payload stays readable and matches
    /// what Supabase returns in Phase 5.
    static let anees: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
}

extension JSONDecoder {
    static let anees: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
