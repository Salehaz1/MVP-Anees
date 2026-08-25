import Foundation

/// The load state of one activity request.
///
/// Six screens make requests that can be in flight, succeed, fail transiently,
/// or fail because the session died. Modelling that once means the six cannot
/// disagree about what "failed" looks like — and, more usefully, cannot each
/// forget a different one of the states.
enum ActivityState<Value> {
    case idle
    case loading
    case loaded(Value)
    case failed(ActivityFailure)

    var value: Value? {
        if case .loaded(let value) = self { return value }
        return nil
    }

    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }

    var failure: ActivityFailure? {
        if case .failed(let failure) = self { return failure }
        return nil
    }
}

/// A failure a screen has to present.
///
/// Carries the decision the UI needs — whether to offer a retry — rather than
/// making every screen re-derive it from a status code.
struct ActivityFailure: Error, Equatable {
    let message: String
    let canRetry: Bool
    /// The session is gone. The screen must not offer a retry; the app signs out.
    let requiresSignIn: Bool

    init(_ error: Error) {
        if let api = error as? APIError {
            message = api.errorDescription ?? "حدث خطأ غير متوقع"
            canRetry = api.isRetryable
            requiresSignIn = api.requiresReauthentication
        } else {
            message = error.localizedDescription
            canRetry = true
            requiresSignIn = false
        }
    }

    init(message: String, canRetry: Bool = true, requiresSignIn: Bool = false) {
        self.message = message
        self.canRetry = canRetry
        self.requiresSignIn = requiresSignIn
    }
}

/// Shared behaviour for the six activity view models.
///
/// `run` funnels every request through one place so no screen can skip the
/// 401 handling: a dead session has to sign the child out rather than show a
/// retry button that will fail identically forever.
@MainActor
class ActivityViewModel: ObservableObject {
    /// Set when a request failed because the session is gone. `RootView`
    /// observes this and signs out.
    @Published private(set) var needsSignIn = false

    /// Runs `work`, mapping thrown errors into an `ActivityFailure`.
    func attempt<Value>(_ work: () async throws -> Value) async -> Result<Value, ActivityFailure> {
        do {
            return .success(try await work())
        } catch {
            let failure = ActivityFailure(error)
            if failure.requiresSignIn { needsSignIn = true }
            return .failure(failure)
        }
    }
}
