import SwiftUI
import UIKit
import XCTest
@testable import Anees

/// Screenshots of حذف الحساب, every step and state, on whatever simulator runs
/// the tests. Off unless a folder is given:
///
///     TEST_RUNNER_ANEES_SCREENSHOTS_DIR=/path xcodebuild test … \
///       -only-testing:AneesTests/AccountDeletionScreenshots
///
/// Long screens are captured as scrolled pages (`-p1`, `-p2`, …), so nothing
/// below the fold on an iPhone SE goes unseen.
@MainActor
final class AccountDeletionScreenshots: XCTestCase {

    private var folder: URL!

    override func setUp() async throws {
        guard let path = ProcessInfo.processInfo.environment["ANEES_SCREENSHOTS_DIR"], !path.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_ANEES_SCREENSHOTS_DIR to write screenshots.")
        }
        folder = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    // MARK: Entry points

    func test01OverviewEntry() async throws {
        let api = FakeSubscriptionAPI()
        let view = SubscriptionFlowView(api: api, store: StoreService(), account: context())
        try await shootPages("del-01-overview-entry", view)
    }

    func test02ChildPickerEntry() async throws {
        let session = AppSession(auth: MockAuthService(latency: .milliseconds(1)), store: InMemorySessionStore())
        try await session.signIn(email: MockAuthService.demoEmail, password: MockAuthService.demoPassword)
        let view = ChildSelectionView()
            .environmentObject(session)
            .environmentObject(StoreService())
            .environmentObject(EntitlementStore(api: FakeSubscriptionAPI()))
            .aneesRightToLeft()
        try await shootPages("del-02-child-picker-entry", view)
    }

    func test03Gate() async throws {
        try await shootPages("del-03-gate", ParentGatedSheet { Text("—") })
    }

    // MARK: Step 1

    func test04ExplainNoSubscription() async throws {
        try await shootPages("del-04-explain", screen { $0.preview = .loaded(Self.free) })
    }

    func test05ExplainBilling() async throws {
        try await shootPages("del-05-explain-subscription", screen { $0.preview = .loaded(Self.billing) })
        try await shootPages("del-05b-explain-subscription-acknowledged", screen {
            $0.preview = .loaded(Self.billing)
            $0.acknowledgedSubscription = true
        })
    }

    func test06PreviewStates() async throws {
        try await shootPages("del-06-loading", DeleteAccountView(context: context(api: SlowAccountAPI())).inStack())
        try await shootPages("del-06b-preview-error", screen { $0.preview = .failed(APIError.offline.errorDescription!) })
    }

    // MARK: Step 2: the typed word and the password

    func test07ConfirmEmpty() async throws {
        try await shootPages("del-07-confirm-empty", screen(step: .confirm))
    }

    func test08ConfirmFilled() async throws {
        try await shootPages("del-08-confirm-filled", screen(step: .confirm) {
            $0.confirmation = "حذف"
            $0.password = "anees1234"
        })
    }

    func test09WrongPassword() async throws {
        try await shootPages("del-09-wrong-password", screen(step: .confirm) {
            $0.confirmation = "حذف"
            $0.errorMessage = "كلمة المرور غير صحيحة، ولم يُحذف شيء. بقيت لك 4 محاولات."
        })
    }

    func test10Locked() async throws {
        try await shootPages("del-10-locked", screen(step: .confirm) {
            $0.confirmation = "حذف"
            $0.lockedUntil = Date().addingTimeInterval(900)
            $0.errorMessage = "أُدخلت كلمة مرور غير صحيحة عدة مرات، ولم يُحذف شيء. حاول مرة أخرى بعد 15 دقيقةً."
        })
    }

    func test11Deleting() async throws {
        try await shootPages("del-11-deleting", screen(step: .confirm) {
            $0.confirmation = "حذف"
            $0.password = "anees1234"
            $0.isDeleting = true
        })
    }

    func test12Failed() async throws {
        try await shootPages("del-12-failed", screen(step: .confirm) {
            $0.confirmation = "حذف"
            $0.password = "anees1234"
            $0.errorMessage = "تعذّر حذف الحساب الآن، ولم يُحذف شيء. حاول مرة أخرى بعد قليل."
        })
    }

    func test13OutcomeUnknown() async throws {
        try await shootPages("del-13-outcome-unknown", screen(step: .confirm) {
            $0.confirmation = "حذف"
            $0.password = "anees1234"
            $0.outcomeUnknown = true
            $0.errorMessage = DeleteAccountViewModel.unknownOutcome
        })
    }

    // MARK: Step 3

    func test14Deleted() async throws {
        try await shootPages("del-14-deleted-subscription-reminder", screen(step: .deleted(stillBilling: true)))
        try await shootPages("del-14b-deleted", screen(step: .deleted(stillBilling: false)))
    }

    // MARK: Building a screen

    private static let free = AccountDeletionPreview(
        subscriptionStillBilling: false, plan: nil, planName: nil, renewsAt: nil, lockedUntil: nil)
    private static let billing = AccountDeletionPreview(
        subscriptionStillBilling: true, plan: "plus", planName: "أنيس بلس",
        renewsAt: Date().addingTimeInterval(28 * 86_400), lockedUntil: nil)

    private func context(api: AccountDeletionAPI = FakeAccountAPI()) -> AccountDeletionContext {
        AccountDeletionContext(
            api: api, childNames: ["ليان", "يوسف"],
            deviceHasSubscription: { false }, purgeLocalData: {}, finish: {})
    }

    private func screen(
        step: DeleteAccountViewModel.Step = .explain,
        _ configure: (DeleteAccountViewModel) -> Void = { _ in }
    ) -> some View {
        let model = DeleteAccountViewModel(context: context())
        model.preview = .loaded(Self.free)
        model.step = step
        configure(model)
        return DeleteAccountView(model: model).inStack()
    }

    // MARK: Rendering

    private func shootPages(_ name: String, _ view: some View) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.screen.bounds
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        try await Task.sleep(for: .seconds(1.5))

        let device = UIDevice.current.name.replacingOccurrences(of: " ", with: "-")
        guard let scroll = Self.scrollViews(in: window).max(by: { $0.contentSize.height < $1.contentSize.height }) else {
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            try XCTUnwrap(image.pngData()).write(to: folder.appendingPathComponent("\(device)-\(name).png"))
            window.isHidden = true
            return
        }
        let maxOffset = max(0, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
        let step = max(scroll.bounds.height - 90, 200)

        var page = 1
        var offset: CGFloat = 0
        while true {
            scroll.setContentOffset(CGPoint(x: 0, y: offset - scroll.adjustedContentInset.top), animated: false)
            try await Task.sleep(for: .seconds(0.4))
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let suffix = maxOffset == 0 ? "" : "-p\(page)"
            try XCTUnwrap(image.pngData()).write(to: folder.appendingPathComponent("\(device)-\(name)\(suffix).png"))
            if offset >= maxOffset || page >= 6 { break }
            offset = min(offset + step, maxOffset)
            page += 1
        }
        window.isHidden = true
    }

    private static func scrollViews(in view: UIView) -> [UIScrollView] {
        var found: [UIScrollView] = []
        if let scroll = view as? UIScrollView { found.append(scroll) }
        return found + view.subviews.flatMap { scrollViews(in: $0) }
    }
}

private extension View {
    /// As it appears inside the gated subscription flow: in a navigation stack.
    func inStack() -> some View {
        NavigationStack { self }
            .tint(AppColors.teal)
            .aneesRightToLeft()
    }
}

/// A preview that never answers: the loading state.
private final class SlowAccountAPI: AccountDeletionAPI, @unchecked Sendable {
    func accountDeletionPreview() async throws -> AccountDeletionPreview {
        try await Task.sleep(for: .seconds(3600))
        throw CancellationError()
    }

    func deleteAccount(password: String) async throws -> AccountDeletionResult {
        throw CancellationError()
    }
}
