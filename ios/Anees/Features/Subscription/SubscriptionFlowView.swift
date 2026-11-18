import StoreKit
import SwiftUI

/// Where a parent manages the family's plan: behind the parent gate, as one
/// presented flow. Everything a purchase can be started from — and every link
/// out of the app — is inside it.
///
/// Present it with `ParentGatedSheet { SubscriptionFlowView(...) }`.
struct SubscriptionFlowView: View {
    @StateObject private var model: SubscriptionViewModel
    @State private var path: [SubscriptionRoute] = []
    @Environment(\.dismiss) private var dismiss
    /// Account deletion, when the presenter is signed in (always, in the app).
    private let account: AccountDeletionContext?

    /// `start` opens straight onto one screen (the plans, the credits…);
    /// `period` picks the plans screen's monthly or annual prices.
    init(
        api: SubscriptionAPI, store: StoreService, start: SubscriptionRoute? = nil, period: String = "monthly",
        account: AccountDeletionContext? = nil
    ) {
        let model = SubscriptionViewModel(api: api, store: store)
        self.account = account
        model.selectedPeriod = period
        _model = StateObject(wrappedValue: model)
        _path = State(initialValue: start.map { [$0] } ?? [])
    }

    var body: some View {
        NavigationStack(path: $path) {
            SubscriptionOverviewView(model: model, canDeleteAccount: account != nil, open: { path.append($0) })
                .navigationTitle("الاشتراك والرصيد")
                .navigationBarTitleDisplayModeInline()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { Image(systemName: AppIcons.close) }
                            .accessibilityLabel(Text("إغلاق"))
                    }
                }
                .navigationDestination(for: SubscriptionRoute.self) { route in
                    switch route {
                    case .plans: PlansView(model: model)
                    case .credits: CreditsView(model: model, open: { path.append($0) })
                    case .history: CreditHistoryView(model: model)
                    case .activeChildren: ChooseActiveChildrenView(model: model)
                    case .deleteAccount:
                        if let account {
                            DeleteAccountView(context: account)
                        }
                    }
                }
        }
        .tint(AppColors.teal)
        .task { await model.loadOverview() }
        .onReceive(model.store.$lastVerifiedState.compactMap { $0 }) { _ in
            // A renewal or an Ask to Buy approval handled in the background.
            Task { await model.refreshAfterChange() }
        }
        .aneesRightToLeft()
    }
}

enum SubscriptionRoute: Hashable {
    case plans
    case credits
    case history
    case activeChildren
    case deleteAccount
}

// MARK: - Overview

struct SubscriptionOverviewView: View {
    @ObservedObject var model: SubscriptionViewModel
    var canDeleteAccount = false
    let open: (SubscriptionRoute) -> Void

    @State private var isShowingManage = false
    @State private var refundTransaction: UInt64?
    @State private var isShowingRefund = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                if let notice = model.notice {
                    NoticeBanner(notice: notice)
                }

                switch model.state {
                case .loaded(let state):
                    planCard(state)
                    creditsCard
                    childrenCard(state)
                    actions(state)
                case .failed(let failure):
                    ActivityError(failure: failure) { Task { await model.loadOverview() } }
                default:
                    ActivityLoading(message: "نجهّز تفاصيل اشتراكك…")
                }

                if canDeleteAccount {
                    accountCard
                }

                LegalFooter()
            }
            .padding(AppSpacing.screenMargin)
        }
        .background(AppColors.background)
        .refreshable { await model.loadOverview() }
        .manageSubscriptions(isPresented: $isShowingManage) {
            Task { await model.refreshAfterChange() }
        }
        .refundRequest(for: refundTransaction, isPresented: $isShowingRefund) {
            Task { await model.refreshAfterChange() }
        }
    }

    // MARK: Plan

    private func planCard(_ state: SubscriptionState) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            HStack(spacing: AppSpacing.md) {
                AneesOwl()
                    .frame(width: 48, height: 52)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    Text("خطتك الحالية")
                        .font(AppTypography.caption)
                        .foregroundStyle(AppColors.inkSoft)
                    Text(state.displayName)
                        .font(AppTypography.headline)
                        .foregroundStyle(AppColors.ink)
                }
                Spacer(minLength: 0)
                AppBadge(
                    text: SubscriptionCopy.status(state),
                    tint: state.status == "active" || state.isFree ? AppColors.teal : AppColors.warning,
                    fill: state.status == "active" || state.isFree ? AppColors.tealSoft : AppColors.warningSoft
                )
            }

            if let period = state.period, !state.isFree {
                Text("اشتراك \(SubscriptionCopy.periodName(period))")
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.inkSoft)
            }
            if let renewal = SubscriptionCopy.renewal(state) {
                Label(renewal, systemImage: "calendar")
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.ink)
            }
            if let next = state.renewsToPlan,
               let name = model.catalogue.value?.plans.first(where: { $0.plan == next })?.displayName {
                Text("سيتحول إلى \(name) عند التجديد")
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.inkSoft)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(padding: AppSpacing.md)
    }

    // MARK: Credits

    @ViewBuilder
    private var creditsCard: some View {
        Button { open(.credits) } label: {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                HStack {
                    Text("رصيد أنيس")
                        .font(AppTypography.bodyEmphasis)
                        .foregroundStyle(AppColors.ink)
                    Spacer(minLength: 0)
                    Image(systemName: AppIcons.next)
                        .foregroundStyle(AppColors.inkFaint)
                        .accessibilityHidden(true)
                }
                switch model.credits {
                case .loaded(let credits):
                    Text(SubscriptionCopy.credits(credits.balance))
                        .font(AppTypography.title)
                        .foregroundStyle(credits.usable ? AppColors.teal : AppColors.inkFaint)
                    Text(creditsLine(credits))
                        .font(AppTypography.caption)
                        .foregroundStyle(AppColors.inkSoft)
                        .arabicText()
                case .failed:
                    Text("تعذّر تحميل الرصيد. اسحب للأسفل للمحاولة مرة أخرى")
                        .font(AppTypography.caption)
                        .foregroundStyle(AppColors.inkSoft)
                default:
                    ProgressView().tint(AppColors.teal)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .appCard(padding: AppSpacing.md)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("يعرض الرصيد وسجلّه"))
    }

    private func creditsLine(_ credits: CreditsState) -> String {
        guard credits.usable else {
            return credits.balance > 0
                ? "الرصيد محفوظ، ويعود قابلًا للاستخدام عند الاشتراك"
                : "الرصيد متاح في أنيس بلس وأنيس العائلة"
        }
        var line = "رصيد واحد مشترك بين كل أطفالك"
        if let end = credits.periodEnd {
            line += "، ويتجدد في \(end.arabicLongDate)"
        }
        return line
    }

    // MARK: Children

    private func childrenCard(_ state: SubscriptionState) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack {
                Text("الأطفال النشطون")
                    .font(AppTypography.bodyEmphasis)
                    .foregroundStyle(AppColors.ink)
                Spacer(minLength: 0)
                Text(SubscriptionCopy.activeChildren(state))
                    .font(AppTypography.bodyEmphasis)
                    .foregroundStyle(AppColors.teal)
            }
            ForEach(state.children) { child in
                HStack(spacing: AppSpacing.sm) {
                    Image(systemName: child.active ? AppIcons.check : AppIcons.lock)
                        .font(AppTypography.icon(.small))
                        .foregroundStyle(child.active ? AppColors.teal : AppColors.lockedAccent)
                        .accessibilityHidden(true)
                    Text(child.name)
                        .font(AppTypography.callout)
                        .foregroundStyle(child.active ? AppColors.ink : AppColors.inkSoft)
                    Spacer(minLength: 0)
                    if !child.active {
                        Text(SubscriptionCopy.pausedReason(child.pausedReason))
                            .font(AppTypography.caption)
                            .foregroundStyle(AppColors.inkSoft)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if state.choiceNeeded {
                Button("اختيار الأطفال النشطين") { open(.activeChildren) }
                    .buttonStyle(.appSecondary)
                    .padding(.top, AppSpacing.xs)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(padding: AppSpacing.md)
    }

    // MARK: Account

    /// Outside the plan's loading states on purpose: deleting the account
    /// must stay reachable when the subscription cannot be loaded.
    private var accountCard: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            Text("الحساب")
                .font(AppTypography.bodyEmphasis)
                .foregroundStyle(AppColors.ink)
            Text("حذف الحساب يحذف بيانات أسرتك كلها من أنيس نهائيًا.")
                .font(AppTypography.caption)
                .foregroundStyle(AppColors.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                open(.deleteAccount)
            } label: {
                Label("حذف الحساب", systemImage: "trash")
                    .foregroundStyle(AppColors.error)
            }
            .buttonStyle(.appTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(padding: AppSpacing.md)
    }

    // MARK: Actions

    private func actions(_ state: SubscriptionState) -> some View {
        VStack(spacing: AppSpacing.sm) {
            Button(state.isFree ? "عرض الخطط" : "تغيير الخطة") { open(.plans) }
                .buttonStyle(.appPrimary)

            if !state.isFree {
                Button("إدارة الاشتراك في App Store") { isShowingManage = true }
                    .buttonStyle(.appSecondary)

                if let productId = state.productId {
                    Button("طلب استرداد المبلغ") {
                        Task {
                            refundTransaction = await model.store.latestTransactionID(for: productId)
                            isShowingRefund = refundTransaction != nil
                        }
                    }
                    .buttonStyle(.appTertiary)
                }
            }

            Button {
                Task { await model.restore() }
            } label: {
                SubmitLabel(title: "استعادة المشتريات", isLoading: model.isRestoring)
            }
            .buttonStyle(.appTertiary)
            .disabled(model.isRestoring)
        }
    }
}

// MARK: - Shared pieces

struct NoticeBanner: View {
    let notice: SubscriptionViewModel.Notice

    var body: some View {
        FormBanner(message: notice.message, kind: {
            switch notice.kind {
            case .success: return .success
            case .info: return .info
            case .error: return .error
            }
        }())
    }
}

/// Terms of Use and Privacy Policy. Shown only inside the gated flow.
struct LegalFooter: View {
    var body: some View {
        HStack(spacing: AppSpacing.lg) {
            Link("شروط الاستخدام", destination: LegalLinks.termsOfUse)
            Link("سياسة الخصوصية", destination: LegalLinks.privacyPolicy)
        }
        .font(AppTypography.caption)
        .foregroundStyle(AppColors.teal)
        .frame(maxWidth: .infinity)
        .padding(.top, AppSpacing.sm)
    }
}

// MARK: - iOS-only StoreKit sheets

extension View {
    /// The App Store's own subscription management sheet.
    @ViewBuilder
    func manageSubscriptions(isPresented: Binding<Bool>, onDismiss: @escaping () -> Void) -> some View {
        #if os(iOS)
        self.manageSubscriptionsSheet(isPresented: isPresented)
            .onChange(of: isPresented.wrappedValue) { _, showing in
                if !showing { onDismiss() }
            }
        #else
        self
        #endif
    }

    /// Apple's refund request sheet for one transaction.
    @ViewBuilder
    func refundRequest(for transaction: UInt64?, isPresented: Binding<Bool>, onDismiss: @escaping () -> Void) -> some View {
        #if os(iOS)
        if let transaction {
            self.refundRequestSheet(for: transaction, isPresented: isPresented) { _ in onDismiss() }
        } else {
            self
        }
        #else
        self
        #endif
    }

    @ViewBuilder
    func navigationBarTitleDisplayModeInline() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}
