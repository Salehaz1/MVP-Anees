import Foundation

/// One `Idempotency-Key` per user action.
///
/// The server charges an action once per key and answers a repeated key with
/// the stored result. So the key must stay the same exactly while the *same*
/// action is being retried and the server may already have done it — and
/// change as soon as it is a new action:
///
///     same input, no answer came back (offline, timed out)   same key
///       the server may have finished it; the retry gets the stored result
///     same input, still running on the server (409)           same key
///     any other answer from the server (success or error)     new key next time
///       it finished there — refunded if it failed, so a repeat would be
///       refused as a reused key
///     different input (another sentence, another letter)      new key
///
/// `fingerprint` is whatever identifies the action's input: the text being
/// checked, the letter and recording, the story's topic and character.
///
/// A class so a view model can hand it to an async request without an
/// `inout` held across a suspension.
final class ActionKey {
    private var fingerprint: String?
    private var key: String?

    /// The key for an attempt at this action.
    func key(for fingerprint: String) -> String {
        if fingerprint == self.fingerprint, let key { return key }
        let fresh = UUID().uuidString
        self.fingerprint = fingerprint
        self.key = fresh
        return fresh
    }

    /// Call with the outcome of the attempt that used `key(for:)`.
    func record(_ error: Error?) {
        guard let error, Self.mayStillBeRunning(error) else {
            fingerprint = nil
            key = nil
            return
        }
    }

    /// No answer, or "still running": the server may hold this action already.
    static func mayStillBeRunning(_ error: Error) -> Bool {
        switch error as? APIError {
        case .offline, .timedOut:
            return true
        case .server(409, "request_in_progress", _):
            return true
        default:
            return false
        }
    }
}

extension Data {
    /// A short identity for a recording or a photo, for `ActionKey`: the same
    /// bytes retried are the same action; a new recording is a new one.
    var actionFingerprint: String {
        var hasher = Hasher()
        hasher.combine(self)
        return "\(count)-\(hasher.finalize())"
    }
}
