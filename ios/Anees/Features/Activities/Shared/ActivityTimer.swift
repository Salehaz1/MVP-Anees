import SwiftUI

// MARK: - Stopwatch

/// Counts the time an activity is actually in front of the child.
///
/// A value type that is told what time it is rather than asking, so the rule —
/// time in the background does not count — is tested with made-up dates
/// instead of by waiting.
struct ActivityStopwatch: Equatable {
    /// Under this, the child opened the activity and backed straight out.
    static let minimumSeconds = 5
    /// One sitting counts for half an hour at most. The server caps at the same
    /// figure; a phone left open on a table is not thirty-one minutes of practice.
    static let maximumSeconds = 1800

    private var banked: TimeInterval = 0
    private var runningSince: Date?

    var isRunning: Bool { runningSince != nil }

    mutating func start(at now: Date) {
        guard runningSince == nil else { return }
        runningSince = now
    }

    /// The app left the foreground. What has run so far is kept.
    mutating func pause(at now: Date) {
        guard let since = runningSince else { return }
        banked += max(0, now.timeIntervalSince(since))
        runningSince = nil
    }

    /// Whole seconds so far.
    func elapsed(at now: Date) -> Int {
        let running = runningSince.map { max(0, now.timeIntervalSince($0)) } ?? 0
        return Int(banked + running)
    }

    /// What to report when the activity closes, or `nil` if it was too brief
    /// to be worth a request.
    func reportable(at now: Date) -> Int? {
        let seconds = elapsed(at: now)
        guard seconds >= Self.minimumSeconds else { return nil }
        return min(seconds, Self.maximumSeconds)
    }
}

// MARK: - Modifier

/// Times an activity while it is on screen and reports the total once, when it
/// closes.
///
/// One modifier on the sheet rather than a timer in each of six screens: the
/// six would each start and stop at slightly different moments, and the weekly
/// chart would be comparing six definitions of "time spent".
///
/// It replaces the server's old estimates, which added a fixed minute or three
/// per graded attempt whatever really happened.
private struct ActivityTimer: ViewModifier {
    let module: LearningModule
    let api: AneesAPI
    let childId: String

    @Environment(\.scenePhase) private var scenePhase
    @State private var stopwatch = ActivityStopwatch()

    func body(content: Content) -> some View {
        content
            .onAppear { stopwatch.start(at: .now) }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    stopwatch.start(at: .now)
                } else {
                    stopwatch.pause(at: .now)
                }
            }
            .onDisappear { report() }
    }

    private func report() {
        stopwatch.pause(at: .now)
        guard let seconds = stopwatch.reportable(at: .now) else { return }
        stopwatch = ActivityStopwatch()

        // Not awaited by anything. The activity is already closing, and a
        // failure here costs a few minutes on a chart — not worth an error in
        // front of a child who has just finished something.
        let api = api
        let childId = childId
        let activity = module.rawValue
        Task {
            _ = try? await api.recordTime(childId: childId, activity: activity, seconds: seconds)
        }
    }
}

extension View {
    /// Counts the time this activity is on screen towards `childId`'s day.
    func timed(as module: LearningModule, api: AneesAPI, childId: String) -> some View {
        modifier(ActivityTimer(module: module, api: api, childId: childId))
    }
}
