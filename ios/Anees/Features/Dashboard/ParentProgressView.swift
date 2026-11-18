import SwiftUI

// MARK: - Gate

/// The question a parent answers to go further. A new question after every
/// wrong answer.
struct ParentGateView: View {
    let onPass: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var gate: ParentGate
    @State private var answer = ""
    @State private var wasWrong = false
    @FocusState private var isFocused: Bool

    init(gate: ParentGate, onPass: @escaping () -> Void) {
        _gate = State(initialValue: gate)
        self.onPass = onPass
    }

    var body: some View {
        VStack(spacing: AppSpacing.lg) {
            HStack {
                Button { dismiss() } label: { Image(systemName: AppIcons.close) }
                    .buttonStyle(.appIcon(tint: AppColors.inkSoft))
                    .accessibilityLabel(Text("إغلاق"))
                Spacer(minLength: 0)
            }

            Image(systemName: AppIcons.lock)
                .font(AppTypography.icon(.feature))
                .foregroundStyle(AppColors.teal)
                .accessibilityHidden(true)

            VStack(spacing: AppSpacing.sm) {
                Text("هذا القسم لوليّ الأمر")
                    .font(AppTypography.headline)
                    .foregroundStyle(AppColors.ink)
                Text("أجب عن السؤال للمتابعة")
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.inkSoft)
            }

            Text(gate.question)
                .font(AppTypography.title)
                .foregroundStyle(AppColors.ink)
                .multilineTextAlignment(.center)
                .id(gate)
                .transition(.opacity)

            TextField("الجواب", text: $answer)
                .numberPadKeyboard()
                .multilineTextAlignment(.center)
                .font(AppTypography.numeral)
                .foregroundStyle(AppColors.ink)
                .frame(minHeight: AppSpacing.minTouchTarget)
                .background(
                    RoundedRectangle(cornerRadius: AppCornerRadius.md, style: .continuous)
                        .fill(AppColors.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: AppCornerRadius.md, style: .continuous)
                        // Amber, not red. A wrong sum is not a failure of
                        // anything — and it may well be a child guessing.
                        .strokeBorder(wasWrong ? AppColors.warning : AppColors.border, lineWidth: 1.5)
                )
                .focused($isFocused)
                .onChange(of: answer) { _, newValue in if !newValue.isEmpty { wasWrong = false } }
                .accessibilityLabel(Text("الجواب"))

            if wasWrong {
                Text("ليس هذا الجواب. جرّب هذا السؤال الجديد")
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.inkSoft)
            }

            Button("متابعة") {
                if gate.accepts(answer) {
                    onPass()
                } else {
                    wasWrong = true
                    answer = ""
                    gate = gate.next()
                }
            }
            .buttonStyle(.appPrimary(isEnabled: !answer.isEmpty))
            .disabled(answer.isEmpty)

            Spacer(minLength: 0)
        }
        .padding(AppSpacing.screenMargin)
        .background(AppColors.background.ignoresSafeArea())
        .onAppear { isFocused = true }
        .aneesRightToLeft()
    }
}

// MARK: - Parent view

/// The same child's progress, stated exactly.
///
/// Everything here is the figures behind what the child's view shows as stars
/// and words: percentages, attempt counts, minutes, the spelling rules that
/// keep coming up, and the half of the summary that was written about the
/// child rather than to them.
///
/// It is given a `ChildProgress` rather than fetching one. The figures a
/// parent reads are the ones that were on the child's screen a moment ago, not
/// a second answer from a second request.
struct ParentProgressView: View {
    let child: Child
    let progress: ChildProgress
    let insights: ChildInsights?
    /// تقرير الأسبوع, loaded with the dashboard when the plan includes it.
    var weeklyReport: ActivityState<WeeklyReport> = .idle

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: AppSession
    @EnvironmentObject private var store: StoreService
    @EnvironmentObject private var entitlements: EntitlementStore
    @State private var isShowingSubscription = false
    /// Which subscription screen the next presentation opens on.
    @State private var subscriptionStart: SubscriptionRoute?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: AppSpacing.md) {
                Button { dismiss() } label: { Image(systemName: AppIcons.close) }
                    .buttonStyle(.appIcon(tint: AppColors.inkSoft))
                    .accessibilityLabel(Text("إغلاق"))

                Text("عرض وليّ الأمر")
                    .font(AppTypography.headline)
                    .foregroundStyle(AppColors.ink)

                Spacer(minLength: 0)

                // The subscription screens are their own presentation, so
                // they ask the parent gate again (a pass lasts one screen).
                Button {
                    openSubscription(nil)
                } label: {
                    // The full label where it fits on one line; on a narrow
                    // phone (iPhone SE) the short one, rather than wrapping.
                    ViewThatFits(in: .horizontal) {
                        Label("الاشتراك والرصيد", systemImage: "creditcard").fixedSize()
                        Label("الاشتراك", systemImage: "creditcard").fixedSize()
                    }
                    .font(AppTypography.callout)
                }
                .accessibilityLabel(Text("الاشتراك والرصيد"))
                .foregroundStyle(AppColors.teal)
                .frame(minHeight: AppSpacing.minTouchTarget)
            }
            .padding(.horizontal, AppSpacing.screenMargin)
            .padding(.vertical, AppSpacing.md)

            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.lg) {
                    ChildIdentityCard(child: child)
                    totals
                    SubscriptionSummarySection(entitlements: entitlements, open: openSubscription)
                    summary
                    activities
                    report
                    week
                    errors
                }
                .padding(.horizontal, AppSpacing.screenMargin)
                .padding(.bottom, AppSpacing.xl)
            }
        }
        .background(AppColors.background)
        .sheet(isPresented: $isShowingSubscription, onDismiss: {
            Task { await entitlements.refresh() }
        }) {
            ParentGatedSheet {
                SubscriptionFlowView(api: session.api, store: store, start: subscriptionStart,
                                     account: session.accountDeletionContext(store: store))
            }
        }
        .task { await entitlements.refresh() }
        .aneesRightToLeft()
    }

    // MARK: Sections

    private func openSubscription(_ start: SubscriptionRoute?) {
        subscriptionStart = start
        isShowingSubscription = true
    }

    /// "متاح في أنيس بلس" — the plan that includes a feature, from configuration.
    private func availableIn(_ feature: String) -> String {
        entitlements.cheapestPlan(with: feature).map { "متاح في \($0.displayName)" } ?? "متاح في الخطط المدفوعة"
    }

    @ViewBuilder
    private var report: some View {
        if progress.isLocked("weekly_report") {
            LockedSectionCard(
                title: "تقرير الأسبوع",
                message: "مقارنة أسبوعية لوقت التعلم والأنشطة والنتائج، \(availableIn("weekly_report")).",
                onShowPlans: { openSubscription(.plans) }
            )
        } else {
            WeeklyReportSection(state: weeklyReport)
        }
    }

    private var totals: some View {
        HStack(spacing: AppSpacing.md) {
            StatCard(
                value: progress.points.arabicCount, label: "النقاط",
                icon: AppIcons.star, accent: AppColors.amber
            )
            StatCard(
                value: progress.streakDays.arabicCount,
                label: progress.streakDays.streakNoun,
                icon: AppIcons.streak, accent: AppColors.coral
            )
            StatCard(
                value: progress.totalMinutes.arabicCount, label: "دقيقة إجمالًا",
                icon: AppIcons.progress, accent: AppColors.teal
            )
        }
    }

    @ViewBuilder
    private var summary: some View {
        if progress.isLocked("dashboard_ai_summary") {
            LockedSectionCard(
                title: "ملخص أنيس",
                message: "ملخص لنقاط قوة طفلك وما يحتاج إلى تدريب، مع نصائح لك، \(availableIn("dashboard_ai_summary")).",
                onShowPlans: { openSubscription(.plans) }
            )
        } else {
            unlockedSummary
        }
    }

    @ViewBuilder
    private var unlockedSummary: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            SectionHeader(title: "ملخص أنيس")

            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                if let insights, insights.status == .ready, let text = insights.parentSummary {
                    Text(text)
                        .font(AppTypography.callout)
                        .foregroundStyle(AppColors.ink)
                        .arabicText()

                    ForEach(insights.parentTips, id: \.self) { tip in
                        HStack(alignment: .firstTextBaseline, spacing: AppSpacing.sm) {
                            Image(systemName: AppIcons.check)
                                .font(AppTypography.icon(.small))
                                .foregroundStyle(AppColors.teal)
                                .accessibilityHidden(true)
                            Text(tip)
                                .font(AppTypography.callout)
                                .foregroundStyle(AppColors.inkSoft)
                                .arabicText()
                        }
                    }

                    Text("كُتب هذا الملخص آليًّا من نتائج طفلك في التطبيق.")
                        .font(AppTypography.caption)
                        .foregroundStyle(AppColors.inkFaint)
                        .arabicText()
                } else {
                    Text(summaryFallback)
                        .font(AppTypography.callout)
                        .foregroundStyle(AppColors.inkSoft)
                        .arabicText()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(AppSpacing.md)
            .background(
                RoundedRectangle(cornerRadius: AppCornerRadius.lg, style: .continuous)
                    .fill(AppColors.mint)
            )
        }
    }

    private var summaryFallback: String {
        guard let insights, insights.status == .notEnough else {
            return "تعذّر تجهيز الملخص الآن. أغلق هذه الصفحة واسحب لوحة التقدم إلى الأسفل للمحاولة مرة أخرى."
        }
        let remaining = max(insights.attemptsNeeded - insights.gradedAttempts, 1)
        let activities = remaining.arabicCounted(
            singular: "نشاط واحد", dual: "نشاطان", plural: "أنشطة", accusative: "نشاطًا"
        )
        return "لا توجد نتائج كافية لكتابة ملخص بعد. يتبقّى \(activities)."
    }

    private var activities: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            SectionHeader(title: "التقدم في كل نشاط")
            VStack(spacing: AppSpacing.sm) {
                ForEach(progress.activities) { activity in
                    ParentActivityRow(activity: activity)
                }
            }
        }
    }

    private var week: some View {
        let summary = WeekSummary(progress.weeklyActivity)
        return VStack(alignment: .leading, spacing: AppSpacing.md) {
            SectionHeader(title: "نشاط آخر سبعة أيام")
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                WeekChart(week: summary, showsMinutes: true)
                Text(summary.parentLine)
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.ink)
                Text("الأرقام فوق الأعمدة بالدقائق. العمود الباهت يوم فُتح فيه نشاط دون إكماله.")
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.inkSoft)
                    .arabicText()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .appCard(padding: AppSpacing.md)
        }
    }

    @ViewBuilder
    private var errors: some View {
        if progress.isLocked("dashboard_advanced") {
            LockedSectionCard(
                title: "قواعد الإملاء التي تتكرر",
                message: "الأخطاء الإملائية التي تتكرر عند طفلك، مع أمثلة لما يحتاج إلى تدريب، \(availableIn("dashboard_advanced")).",
                onShowPlans: { openSubscription(.plans) }
            )
        } else if !progress.commonErrors.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                SectionHeader(title: "قواعد الإملاء التي تتكرر")
                ForEach(progress.commonErrors) { item in
                    CommonErrorRow(error: item)
                }
            }
        }
    }
}

// MARK: - Activity row (parent)

/// One activity with its exact figures.
private struct ParentActivityRow: View {
    let activity: ActivityProgress

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.sm) {
                ModuleIllustration(module: activity.module)
                    .frame(width: 28, height: 28)

                Text(activity.module.title)
                    .font(AppTypography.bodyEmphasis)
                    .foregroundStyle(AppColors.ink)

                Spacer(minLength: AppSpacing.sm)

                if let score = activity.score {
                    Text("\(score)%".forcedLTR)
                        .font(AppTypography.bodyEmphasis)
                        .foregroundStyle(AppColors.ink)
                }
            }

            if let score = activity.score {
                AppProgressBar(
                    progress: Double(score) / 100,
                    tint: activity.module.accent,
                    track: activity.module.fill
                )
            }

            Text(detail)
                .font(AppTypography.caption)
                .foregroundStyle(AppColors.inkSoft)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(padding: AppSpacing.md)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        guard activity.count > 0 else { return "لم يبدأ بعد" }
        guard let caption = activity.scoreCaption else { return activity.countLabel }
        return "\(activity.countLabel) · \(caption)"
    }
}

private extension View {
    /// `keyboardType` does not exist on the macOS SDK that the headless
    /// typecheck and the logic probe compile against.
    @ViewBuilder
    func numberPadKeyboard() -> some View {
        #if os(iOS)
        self.keyboardType(.numberPad)
        #else
        self
        #endif
    }
}
