import Foundation
import StoreKit

/// What the screens show for one App Store product: its localised price, its
/// billing period, and its free trial. Built from StoreKit's `Product` and
/// nothing else — the app has no prices of its own.
struct StoreOffer: Equatable {
    let productId: String
    /// `Product.displayPrice`, localised by the App Store.
    let displayPrice: String
    /// monthly | annual
    let period: String
    /// The introductory free trial, in days, if the product has one.
    let freeTrialDays: Int?

    init(productId: String, displayPrice: String, period: String, freeTrialDays: Int?) {
        self.productId = productId
        self.displayPrice = displayPrice
        self.period = period
        self.freeTrialDays = freeTrialDays
    }

    init(_ product: Product) {
        let unit = product.subscription?.subscriptionPeriod.unit
        self.init(
            productId: product.id,
            displayPrice: product.displayPrice,
            period: unit == .year ? "annual" : "monthly",
            freeTrialDays: Self.trialDays(product)
        )
    }

    private static func trialDays(_ product: Product) -> Int? {
        guard let offer = product.subscription?.introductoryOffer, offer.paymentMode == .freeTrial else { return nil }
        let value = offer.period.value
        switch offer.period.unit {
        case .day: return value
        case .week: return value * 7
        case .month: return value * 30
        case .year: return value * 365
        @unknown default: return nil
        }
    }
}

/// What the store needs from the backend: a verdict on a signed transaction.
protocol PurchaseVerifying: Sendable {
    func verifyPurchase(signedTransaction: String, signedRenewalInfo: String?) async throws -> SubscriptionState
}

extension AneesAPI: PurchaseVerifying {}

/// StoreKit 2, and nothing the app decides on its own.
///
/// The rules this type exists to keep:
///
/// - **The entitlement comes from the server.** A purchase is sent to
///   `POST /subscriptions/verify`, which checks Apple's signature; the screens
///   then show `GET /subscription`. Nothing here unlocks a feature.
/// - **A transaction is finished only after the server has its answer.** If the
///   backend is unreachable the transaction stays unfinished, and StoreKit
///   hands it back on the next launch (`Transaction.unfinished`) or through
///   `Transaction.updates`. A definite refusal (the subscription belongs to
///   another account, or the data does not verify) is also an answer: it is
///   finished so it does not come back forever.
/// - **Pending and unverified are not purchases.** Ask to Buy waiting for a
///   parent, or a transaction whose signature StoreKit could not check, is
///   never sent and never unlocks anything.
/// - **The account token is the parent's id.** Apple returns it inside the
///   signed transaction, and the server matches it to the account.
@MainActor
final class StoreService: ObservableObject {

    enum ProductsState: Equatable {
        case idle
        case loading
        case loaded
        case unavailable(String)
    }

    enum PurchaseOutcome: Equatable {
        case purchased(SubscriptionState)
        /// Ask to Buy, or a payment that needs action: nothing changes yet.
        case pending
        case cancelled
        case failed(String)
    }

    enum RestoreOutcome: Equatable {
        case restored(SubscriptionState)
        case nothingToRestore
        case failed(String)
    }

    @Published private(set) var products: [String: Product] = [:]
    /// What the screens show, one per product StoreKit returned. Set only from
    /// StoreKit here; tests (`@testable`) may supply their own.
    @Published internal(set) var offers: [String: StoreOffer] = [:]
    @Published internal(set) var productsState: ProductsState = .idle
    /// Whether this Apple account may still take the free trial. From
    /// StoreKit; the trial line is shown only when it is true.
    @Published internal(set) var isEligibleForIntroOffer = false
    @Published private(set) var purchasingProductId: String?
    /// The newest state the server returned for a transaction handled in the
    /// background (a renewal, an Ask to Buy approval). Screens refresh on it.
    @Published private(set) var lastVerifiedState: SubscriptionState?

    private var backend: PurchaseVerifying?
    private var accountToken: () -> UUID? = { nil }
    private var updates: Task<Void, Never>?

    // MARK: - Launch

    /// Called once at launch: listens for transactions StoreKit delivers
    /// outside a purchase — renewals, refunds, Ask to Buy approvals, purchases
    /// made on another device — and retries any left unfinished.
    func start(backend: PurchaseVerifying, accountToken: @escaping () -> UUID?) {
        self.backend = backend
        self.accountToken = accountToken
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                await self?.handleInBackground(result)
            }
        }
        Task { await processUnfinished() }
    }

    /// Sends every unfinished transaction to the server again. Run at launch
    /// and after sign-in, when the server can finally attribute them.
    func processUnfinished() async {
        for await result in Transaction.unfinished {
            await handleInBackground(result)
        }
    }

    private func handleInBackground(_ result: VerificationResult<Transaction>) async {
        _ = try? await verifyAndFinish(result)
    }

    // MARK: - Products

    func loadProducts(_ ids: [String]) async {
        guard !ids.isEmpty else { return }
        productsState = .loading
        do {
            let loaded = try await Product.products(for: ids)
            products = Dictionary(uniqueKeysWithValues: loaded.map { ($0.id, $0) })
            offers = products.mapValues(StoreOffer.init)
            if loaded.isEmpty {
                productsState = .unavailable("الأسعار غير متاحة الآن. تحقق من الاتصال وحاول مرة أخرى")
                return
            }
            if let subscription = loaded.compactMap(\.subscription).first {
                isEligibleForIntroOffer = await subscription.isEligibleForIntroOffer
            }
            productsState = .loaded
        } catch {
            productsState = .unavailable("تعذّر الوصول إلى متجر App Store. حاول مرة أخرى")
        }
    }

    // MARK: - Purchase

    func purchase(_ product: Product) async -> PurchaseOutcome {
        guard let token = accountToken() else {
            return .failed("تعذّر التعرّف على الحساب. سجّل الدخول مرة أخرى")
        }
        purchasingProductId = product.id
        defer { purchasingProductId = nil }

        let result: Product.PurchaseResult
        do {
            result = try await product.purchase(options: [.appAccountToken(token)])
        } catch {
            return .failed("لم تكتمل عملية الشراء. حاول مرة أخرى")
        }

        switch result {
        case .success(let verification):
            do {
                return .purchased(try await verifyAndFinish(verification))
            } catch {
                return .failed(Self.message(for: error))
            }
        case .pending:
            return .pending
        case .userCancelled:
            return .cancelled
        @unknown default:
            return .failed("لم تكتمل عملية الشراء. حاول مرة أخرى")
        }
    }

    // MARK: - Restore

    /// Asks the App Store for this Apple account's purchases and sends each
    /// current subscription to the server, which links it to this account — or
    /// refuses, naming the account it belongs to.
    ///
    /// `syncWithAppStore` is false only in tests, where `AppStore.sync()` would
    /// ask to sign in.
    func restore(syncWithAppStore: Bool = true) async -> RestoreOutcome {
        if syncWithAppStore {
            do {
                try await AppStore.sync()
            } catch {
                return .failed("تعذّر الوصول إلى متجر App Store. حاول مرة أخرى")
            }
        }

        var restored: SubscriptionState?
        var firstError: Error?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result,
                  transaction.productType == .autoRenewable else { continue }
            do {
                restored = try await verifyAndFinish(result)
            } catch {
                firstError = firstError ?? error
            }
        }

        if let restored { return .restored(restored) }
        if let firstError { return .failed(Self.message(for: firstError)) }
        return .nothingToRestore
    }

    // MARK: - Account deletion

    /// Whether this device's Apple account has a current Anees subscription.
    /// A second source for the deletion warning, besides the server: a
    /// purchase the server has not linked yet still bills.
    func hasCurrentSubscription() async -> Bool {
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.productType == .autoRenewable,
               transaction.revocationDate == nil {
                return true
            }
        }
        return false
    }

    /// Forgets the deleted account's last server answer.
    func clearAccountState() {
        lastVerifiedState = nil
        purchasingProductId = nil
    }

    // MARK: - Refunds

    /// The newest transaction for a product, for the refund request sheet.
    func latestTransactionID(for productId: String) async -> UInt64? {
        guard let result = await Transaction.latest(for: productId),
              case .verified(let transaction) = result else { return nil }
        return transaction.id
    }

    // MARK: - The one path to the server

    private func verifyAndFinish(_ result: VerificationResult<Transaction>) async throws -> SubscriptionState {
        guard case .verified(let transaction) = result else { throw StoreFailure.unverified }
        guard transaction.productType == .autoRenewable else { throw StoreFailure.notASubscription }
        guard let backend else { throw StoreFailure.notReady }

        do {
            let state = try await backend.verifyPurchase(
                signedTransaction: result.jwsRepresentation,
                signedRenewalInfo: await renewalInfo(for: transaction)
            )
            await transaction.finish()
            lastVerifiedState = state
            return state
        } catch let error as APIError where error.isDefiniteRefusal {
            await transaction.finish()
            throw error
        }
    }

    private func renewalInfo(for transaction: Transaction) async -> String? {
        guard let group = transaction.subscriptionGroupID,
              let statuses = try? await Product.SubscriptionInfo.status(for: group) else { return nil }
        for status in statuses {
            if case .verified(let info) = status.renewalInfo,
               info.originalTransactionID == transaction.originalID {
                return status.renewalInfo.jwsRepresentation
            }
        }
        return nil
    }

    private enum StoreFailure: Error {
        case unverified
        case notASubscription
        case notReady
    }

    static func message(for error: Error) -> String {
        switch error {
        case let api as APIError:
            return api.errorDescription ?? "حدث خطأ غير متوقع. حاول مرة أخرى"
        case StoreFailure.unverified:
            return "تعذّر التحقق من عملية الشراء"
        default:
            return "لم تكتمل العملية. حاول مرة أخرى"
        }
    }
}

private extension APIError {
    /// The server looked at the transaction and said no for good: it will not
    /// verify, it is not one of our products, or it belongs to another account.
    var isDefiniteRefusal: Bool {
        if case .server(let status, _, _) = self {
            return [400, 409, 422].contains(status)
        }
        return false
    }
}
