import Foundation

/// What a parent's deletion of the account needs, handed to the gated
/// subscription flow by whoever presents it. Built by `AppSession`.
struct AccountDeletionContext {
    let api: AccountDeletionAPI
    /// The children whose profiles will be deleted, by name.
    let childNames: [String]
    /// Whether this device's Apple account has a current subscription
    /// (StoreKit) — a second source for the warning, besides the server.
    let deviceHasSubscription: @MainActor () async -> Bool
    /// Removes everything the app keeps on the device about the family. Runs
    /// the moment the server confirms the deletion.
    let purgeLocalData: @MainActor () -> Void
    /// Leaves the deleted account for the sign-in screen.
    let finish: @MainActor () -> Void
}

/// حذف الحساب: explanation → typed confirmation and password → deleted.
///
/// Nothing is deleted until the server has checked the password again; every
/// failure before that says nothing was deleted, and a lost answer says that
/// retrying is safe (the server answers `deleted` to a second request).
@MainActor
final class DeleteAccountViewModel: ObservableObject {

    enum Step: Equatable {
        case explain
        case confirm
        case deleted(stillBilling: Bool)
    }

    enum Preview: Equatable {
        case loading
        case loaded(AccountDeletionPreview)
        case failed(String)
    }

    /// The subscription Apple keeps billing after the account is gone.
    struct BillingWarning: Equatable {
        /// أنيس بلس, from the server; nil when only StoreKit knows of it.
        let planName: String?
        let renewsAt: Date?
    }

    /// The word typed to confirm.
    static let confirmationWord = "حذف"

    @Published var preview: Preview = .loading
    @Published var step: Step = .explain
    @Published var deviceHasSubscription = false
    @Published var acknowledgedSubscription = false
    @Published var confirmation = ""
    @Published var password = ""
    @Published var isDeleting = false
    @Published var errorMessage: String?
    /// The answer was lost: the account may or may not be deleted.
    @Published var outcomeUnknown = false
    @Published var lockedUntil: Date?

    let childNames: [String]
    private let context: AccountDeletionContext
    private let now: () -> Date

    init(context: AccountDeletionContext, now: @escaping () -> Date = Date.init) {
        self.context = context
        self.childNames = context.childNames
        self.now = now
    }

    // MARK: - Loading

    func load() async {
        preview = .loading
        async let device = context.deviceHasSubscription()
        do {
            let loaded = try await context.api.accountDeletionPreview()
            deviceHasSubscription = await device
            lockedUntil = loaded.lockedUntil
            preview = .loaded(loaded)
        } catch {
            _ = await device
            preview = .failed(Self.message(for: error))
        }
    }

    // MARK: - Step 1: what will be deleted

    var billingWarning: BillingWarning? {
        guard case .loaded(let loaded) = preview else { return nil }
        if loaded.subscriptionStillBilling {
            return BillingWarning(planName: loaded.planName, renewsAt: loaded.renewsAt)
        }
        return deviceHasSubscription ? BillingWarning(planName: nil, renewsAt: nil) : nil
    }

    var canContinue: Bool {
        guard case .loaded = preview else { return false }
        return billingWarning == nil || acknowledgedSubscription
    }

    func continueToConfirmation() {
        guard canContinue else { return }
        errorMessage = nil
        step = .confirm
    }

    func backToExplanation() {
        guard !isDeleting else { return }
        step = .explain
    }

    // MARK: - Step 2: confirm and delete

    /// "حذف" typed any reasonable way: with or without diacritics or
    /// elongation, any alef form, surrounding spaces.
    var isConfirmationTyped: Bool {
        Self.normalized(confirmation) == Self.confirmationWord
    }

    var isLocked: Bool {
        guard let lockedUntil else { return false }
        return lockedUntil > now()
    }

    var canDelete: Bool {
        isConfirmationTyped && !password.isEmpty && !isDeleting && !isLocked
    }

    func delete() async {
        guard canDelete, step == .confirm else { return }
        isDeleting = true
        errorMessage = nil
        defer { isDeleting = false }

        do {
            let result = try await context.api.deleteAccount(password: password)
            password = ""
            outcomeUnknown = false
            context.purgeLocalData()
            step = .deleted(stillBilling: result.subscriptionStillBilling || billingWarning != nil)
        } catch let error as APIError {
            handle(error)
        } catch {
            outcomeUnknown = true
            errorMessage = Self.unknownOutcome
        }
    }

    func finish() {
        context.finish()
    }

    private func handle(_ error: APIError) {
        switch error {
        case .server(_, AccountDeletionErrorCode.wrongPassword?, let message):
            password = ""
            outcomeUnknown = false
            errorMessage = message ?? "كلمة المرور غير صحيحة، ولم يُحذف شيء."
        case .server(_, AccountDeletionErrorCode.locked?, let message):
            password = ""
            outcomeUnknown = false
            errorMessage = message ?? "أُدخلت كلمة مرور غير صحيحة عدة مرات، ولم يُحذف شيء. حاول لاحقًا."
            // The server's lock time, for the disabled button; refreshed in the
            // background so a stale screen cannot keep it locked forever.
            lockedUntil = now().addingTimeInterval(60)
            Task { await refreshLock() }
        case .server(_, AccountDeletionErrorCode.unknown?, _), .offline, .timedOut:
            // The request may have reached the server. Retrying is safe.
            outcomeUnknown = true
            errorMessage = Self.unknownOutcome
        case .server(_, _, let message?):
            outcomeUnknown = false
            errorMessage = message
        default:
            outcomeUnknown = false
            errorMessage = "تعذّر حذف الحساب الآن، ولم يُحذف شيء. حاول مرة أخرى بعد قليل."
        }
    }

    private func refreshLock() async {
        if let loaded = try? await context.api.accountDeletionPreview() {
            lockedUntil = loaded.lockedUntil
        }
    }

    static let unknownOutcome =
        "انقطع الاتصال قبل أن يصلنا الرد، فلا نعرف إن كان الحذف قد تمّ. أعد المحاولة، فإعادة المحاولة آمنة ولن تحذف شيئًا مرتين."

    private static func message(for error: Error) -> String {
        (error as? APIError)?.errorDescription ?? "تعذّر تحميل تفاصيل الحساب. حاول مرة أخرى"
    }

    // MARK: - Typed confirmation

    /// Removes harakat, superscript alef and tatweel; folds أ إ آ ٱ into ا;
    /// trims and collapses spaces.
    nonisolated static func normalized(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x064B...0x0652, 0x0670, 0x0640:
                continue
            case 0x0623, 0x0625, 0x0622, 0x0671:
                scalars.append(Unicode.Scalar(0x0627)!)
            default:
                scalars.append(scalar)
            }
        }
        return String(scalars)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}

// MARK: - Wording

enum DeleteAccountCopy {

    /// "ليان ويوسف", "ليان وسارة ويوسف"
    static func childList(_ names: [String]) -> String? {
        let names = names.map(\.bidiIsolated)
        guard let last = names.last else { return nil }
        guard names.count > 1 else { return last }
        return names.dropLast().joined(separator: "، ") + " و" + last
    }

    static func childrenLine(_ names: [String]) -> String {
        guard let list = childList(names) else { return "ملفات الأطفال" }
        return names.count == 1 ? "ملف طفلك \(list)" : "ملفات أطفالك: \(list)"
    }

    static func billingLine(_ warning: DeleteAccountViewModel.BillingWarning, now: Date = Date()) -> String {
        guard let planName = warning.planName else {
            return "يوجد اشتراك في أنيس فعّال على حساب Apple في هذا الجهاز."
        }
        if let renewsAt = warning.renewsAt, renewsAt > now {
            return "اشتراك \(planName) فعّال، ويتجدد تلقائيًا في \(renewsAt.arabicLongDate)."
        }
        return "اشتراك \(planName) ما زال قائمًا، وتحاول Apple تجديده."
    }

    static let billingConsequence =
        "حذف الحساب لا يلغي الاشتراك، وستستمر Apple في تحصيل رسومه حتى تلغيه من App Store."
}
