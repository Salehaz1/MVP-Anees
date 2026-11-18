import SwiftUI

/// The family's AI credits: one balance shared by every child.
///
/// Parent-facing only. Children never see credits — an activity a child
/// cannot afford says "أنيس يحتاج مساعدة وليّ أمرك" and nothing about numbers.
struct CreditsView: View {
    @ObservedObject var model: SubscriptionViewModel
    let open: (SubscriptionRoute) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                switch model.credits {
                case .loaded(let credits):
                    balance(credits)
                    costs
                    Button("سجلّ الرصيد") { open(.history) }
                        .buttonStyle(.appSecondary)
                case .failed(let failure):
                    ActivityError(failure: failure) { Task { await model.loadOverview() } }
                default:
                    ActivityLoading(message: "نجهّز رصيدك…")
                }
            }
            .padding(AppSpacing.screenMargin)
        }
        .background(AppColors.background)
        .refreshable { await model.refreshAfterChange() }
        .navigationTitle("رصيد أنيس")
        .navigationBarTitleDisplayModeInline()
    }

    private func balance(_ credits: CreditsState) -> some View {
        VStack(spacing: AppSpacing.sm) {
            Text("الرصيد المتاح")
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.inkSoft)
            Text(credits.balance.arabicCount)
                .font(AppTypography.display)
                .foregroundStyle(credits.usable ? AppColors.teal : AppColors.inkFaint)
            Text(SubscriptionCopy.creditsNoun(credits.balance))
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.inkSoft)

            Group {
                if credits.usable {
                    if let end = credits.periodEnd {
                        Text("تُضاف \(SubscriptionCopy.credits(credits.monthlyCredits)) جديدة في \(end.arabicLongDate)")
                    }
                    Text("رصيد واحد مشترك بين كل أطفالك")
                } else if credits.balance > 0 {
                    Text("الرصيد محفوظ، ويعود قابلًا للاستخدام عند الاشتراك")
                } else {
                    Text("الرصيد متاح في أنيس بلس وأنيس العائلة")
                }
            }
            .font(AppTypography.caption)
            .foregroundStyle(AppColors.inkSoft)
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .appCard(padding: AppSpacing.lg)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var costs: some View {
        if let catalogue = model.catalogue.value {
            let paid = catalogue.creditCosts.filter { $0.cost > 0 }
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                SectionHeader(title: "ما تستهلكه الأنشطة")
                VStack(spacing: 0) {
                    ForEach(paid) { item in
                        HStack {
                            Text(item.label)
                                .font(AppTypography.callout)
                                .foregroundStyle(AppColors.ink)
                            Spacer(minLength: AppSpacing.sm)
                            Text(SubscriptionCopy.credits(item.cost))
                                .font(AppTypography.callout)
                                .foregroundStyle(AppColors.inkSoft)
                        }
                        .padding(.vertical, AppSpacing.sm)
                        .accessibilityElement(children: .combine)
                        if item.id != paid.last?.id {
                            Divider().overlay(AppColors.border)
                        }
                    }
                }
                .appCard(padding: AppSpacing.md)
                Text("لعبة الكلمات وملخص لوحة التقدم لا يستهلكان رصيدًا. إعادة قراءة الفقرات المحفوظة وأسئلتها مجانية دائمًا، ولا يُخصم شيء إذا تعذّر إكمال النشاط.")
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.inkSoft)
                    .arabicText()
            }
        }
    }
}

// MARK: - History

struct CreditHistoryView: View {
    @ObservedObject var model: SubscriptionViewModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: AppSpacing.sm) {
                switch model.historyState {
                case .loaded where model.history.isEmpty:
                    ActivityEmpty(
                        symbol: "🪶",
                        title: "لا يوجد سجلّ بعد",
                        message: "ستظهر هنا الوحدات المضافة والمستهلكة عند استخدام أنشطة أنيس."
                    )
                case .loaded:
                    ForEach(model.history) { item in
                        CreditHistoryRow(item: item)
                            .onAppear {
                                if item.id == model.history.last?.id {
                                    Task { await model.loadMoreHistory() }
                                }
                            }
                    }
                    if model.isLoadingMoreHistory {
                        ProgressView().tint(AppColors.teal).frame(maxWidth: .infinity)
                    }
                case .failed(let failure):
                    ActivityError(failure: failure) { Task { await model.loadHistory() } }
                default:
                    ActivityLoading(message: "نجهّز السجلّ…")
                }
            }
            .padding(AppSpacing.screenMargin)
        }
        .background(AppColors.background)
        .refreshable { await model.loadHistory() }
        .navigationTitle("سجلّ الرصيد")
        .navigationBarTitleDisplayModeInline()
        .task { await model.loadHistory() }
    }
}

struct CreditHistoryRow: View {
    let item: CreditHistoryItem

    var body: some View {
        HStack(spacing: AppSpacing.md) {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text(item.title)
                    .font(AppTypography.bodyEmphasis)
                    .foregroundStyle(AppColors.ink)
                Text(caption)
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.inkSoft)
            }
            Spacer(minLength: AppSpacing.sm)
            VStack(alignment: .trailing, spacing: AppSpacing.xs) {
                Text(amount)
                    .font(AppTypography.bodyEmphasis)
                    .foregroundStyle(item.amount > 0 ? AppColors.success : AppColors.ink)
                if item.pending {
                    AppBadge(text: "قيد التنفيذ", tint: AppColors.warning, fill: AppColors.warningSoft)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(padding: AppSpacing.md)
        .accessibilityElement(children: .combine)
    }

    private var caption: String {
        [item.childName, item.createdAt.arabicShortDate].compactMap { $0 }.joined(separator: " · ")
    }

    /// "+400" · "−10", isolated so the sign stays on the number's side.
    private var amount: String {
        let sign = item.amount > 0 ? "+" : "−"
        return "\(sign)\(abs(item.amount).arabicCount)".forcedLTR
    }
}
