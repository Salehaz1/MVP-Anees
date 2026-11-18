import SwiftUI

/// The plans, compared, with the App Store's prices.
///
/// What each plan includes comes from `GET /plans` — children, credits,
/// features, free quotas — so a change on the server shows here without a
/// release. The price is StoreKit's `displayPrice`, localised by the App Store;
/// the app never stores or shows a price of its own.
struct PlansView: View {
    @ObservedObject var model: SubscriptionViewModel
    @ObservedObject private var store: StoreService

    init(model: SubscriptionViewModel) {
        self.model = model
        self.store = model.store
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                if let notice = model.notice {
                    NoticeBanner(notice: notice)
                }

                switch model.catalogue {
                case .loaded(let catalogue):
                    periodPicker
                    if case .unavailable(let message) = store.productsState {
                        FormBanner(message: message, kind: .info)
                        Button("إعادة المحاولة") {
                            Task { await store.loadProducts(catalogue.productIds) }
                        }
                        .buttonStyle(.appSecondary)
                    }
                    ForEach(catalogue.plans) { plan in
                        PlanCard(
                            plan: plan,
                            offer: model.offer(for: plan),
                            period: model.selectedPeriod,
                            current: model.state.value,
                            currentRank: model.currentPlan?.rank ?? 0,
                            isEligibleForTrial: store.isEligibleForIntroOffer,
                            pricesLoading: store.productsState == .loading,
                            purchasingProductId: store.purchasingProductId
                        ) { productId in
                            Task { await model.purchase(productId: productId) }
                        }
                    }
                    footer
                case .failed(let failure):
                    ActivityError(failure: failure) { Task { await model.loadOverview() } }
                default:
                    ActivityLoading(message: "نجهّز الخطط…")
                }
            }
            .padding(AppSpacing.screenMargin)
        }
        .background(AppColors.background)
        .navigationTitle("الخطط")
        .navigationBarTitleDisplayModeInline()
    }

    private var periodPicker: some View {
        HStack(spacing: AppSpacing.sm) {
            AppChip(title: "شهري", isSelected: model.selectedPeriod == "monthly") {
                model.selectedPeriod = "monthly"
            }
            AppChip(title: "سنوي", isSelected: model.selectedPeriod == "annual") {
                model.selectedPeriod = "annual"
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("مدة الاشتراك"))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            Button {
                Task { await model.restore() }
            } label: {
                SubmitLabel(title: "استعادة المشتريات", isLoading: model.isRestoring)
            }
            .buttonStyle(.appTertiary)
            .disabled(model.isRestoring)

            Text(SubscriptionCopy.autoRenewTerms)
                .font(AppTypography.caption)
                .foregroundStyle(AppColors.inkSoft)
                .arabicText()

            LegalFooter()
        }
    }
}

// MARK: - One plan

struct PlanCard: View {
    let plan: PlanInfo
    let offer: StoreOffer?
    let period: String
    let current: SubscriptionState?
    let currentRank: Int
    let isEligibleForTrial: Bool
    let pricesLoading: Bool
    let purchasingProductId: String?
    let onBuy: (String) -> Void

    private var isCurrentPlan: Bool { current?.plan == plan.plan }
    private var productInfo: ProductInfo? { plan.products.first { $0.period == period } }
    private var isCurrentProduct: Bool {
        guard let id = productInfo?.productId else { return isCurrentPlan }
        return current?.productId == id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            header
            price
            Divider().overlay(AppColors.border)
            includes
            button
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(padding: AppSpacing.md)
        .overlay(
            RoundedRectangle(cornerRadius: AppCornerRadius.lg, style: .continuous)
                .strokeBorder(isCurrentPlan ? AppColors.teal : Color.clear, lineWidth: 2)
        )
    }

    private var header: some View {
        HStack {
            Text(plan.displayName)
                .font(AppTypography.headline)
                .foregroundStyle(AppColors.ink)
            Spacer(minLength: 0)
            if isCurrentPlan {
                AppBadge(text: "خطتك الحالية")
            }
        }
    }

    // The billed price is the most prominent line; a trial, when there is
    // one, sits beneath it.
    @ViewBuilder
    private var price: some View {
        if plan.isFree {
            Text("مجانًا")
                .font(AppTypography.title)
                .foregroundStyle(AppColors.ink)
        } else if let offer {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text(SubscriptionCopy.price(offer.displayPrice, period: offer.period))
                    .font(AppTypography.title)
                    .foregroundStyle(AppColors.ink)
                if let days = offer.freeTrialDays, isEligibleForTrial, !isCurrentPlan {
                    Text(SubscriptionCopy.trial(days: days, displayPrice: offer.displayPrice, period: offer.period))
                        .font(AppTypography.callout)
                        .foregroundStyle(AppColors.teal)
                }
            }
        } else if pricesLoading {
            ProgressView().tint(AppColors.teal)
        } else {
            Text("السعر غير متاح الآن")
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.inkSoft)
        }
    }

    private var includes: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            row(icon: AppIcons.parentDashboard, text: SubscriptionCopy.childrenLimit(plan.maxActiveChildren))
            if plan.monthlyCredits > 0 {
                row(icon: AppIcons.story, text: "\(SubscriptionCopy.credits(plan.monthlyCredits)) رصيد كل شهر، مشتركة بين الأطفال")
            }
            ForEach(plan.quotas, id: \.operation) { quota in
                row(icon: AppIcons.check, text: "\(SubscriptionCopy.quotaSubject(quota)): \(SubscriptionCopy.quota(quota))")
            }
            ForEach(features, id: \.self) { feature in
                if plan.quotas.contains(where: { SubscriptionCopy.quotaSubject($0) == SubscriptionCopy.featureName(feature) }) {
                    EmptyView()
                } else if plan.includes(feature) {
                    row(icon: AppIcons.check, text: SubscriptionCopy.featureName(feature))
                } else {
                    row(icon: AppIcons.lock, text: SubscriptionCopy.featureName(feature), locked: true)
                }
            }
        }
    }

    /// Every feature any plan mentions, in reading order.
    private var features: [String] {
        let known = SubscriptionCopy.featureOrder
        let extra = plan.features.filter { !known.contains($0) }
        return known + extra
    }

    private func row(icon: String, text: String, locked: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AppSpacing.sm) {
            Image(systemName: icon)
                .font(AppTypography.icon(.small))
                .foregroundStyle(locked ? AppColors.lockedAccent : AppColors.teal)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(text)
                .font(AppTypography.callout)
                .foregroundStyle(locked ? AppColors.inkFaint : AppColors.ink)
                .arabicText()
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(locked ? "\(text): غير متاح" : text))
    }

    @ViewBuilder
    private var button: some View {
        if let info = productInfo, offer != nil {
            let isBuying = purchasingProductId == info.productId
            Button {
                onBuy(info.productId)
            } label: {
                SubmitLabel(title: buttonTitle, isLoading: isBuying)
            }
            .buttonStyle(.appPrimary(isEnabled: !isCurrentProduct && purchasingProductId == nil))
            .disabled(isCurrentProduct || purchasingProductId != nil)
        }
    }

    private var buttonTitle: String {
        if isCurrentProduct { return "خطتك الحالية" }
        if current?.isFree ?? true { return "اشترك في \(plan.displayName)" }
        if plan.rank > currentRank { return "الترقية إلى \(plan.displayName)" }
        if plan.rank < currentRank { return "التحويل إلى \(plan.displayName) عند التجديد" }
        return period == "annual" ? "التحويل إلى الاشتراك السنوي" : "التحويل إلى الاشتراك الشهري"
    }
}
