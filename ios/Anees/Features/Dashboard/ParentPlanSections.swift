import SwiftUI

// MARK: - الاشتراك والرصيد

/// The family's plan on the parent dashboard: what they have, when it renews,
/// the credits every child shares, and how many children are active against
/// the plan's limit. All from the server (`EntitlementStore`).
///
/// Behind the parent gate already, and each button opens the subscription
/// screens behind it again — a pass lasts for one presented screen.
struct SubscriptionSummarySection: View {
    @ObservedObject var entitlements: EntitlementStore
    let open: (SubscriptionRoute?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            SectionHeader(title: "الاشتراك والرصيد")

            VStack(alignment: .leading, spacing: AppSpacing.md) {
                if let state = entitlements.subscription {
                    plan(state)
                    Divider().overlay(AppColors.border)
                    credits
                    Divider().overlay(AppColors.border)
                    children(state)
                    actions(state)
                } else {
                    HStack(spacing: AppSpacing.sm) {
                        ProgressView().tint(AppColors.teal)
                        Text("نجهّز تفاصيل الاشتراك…")
                            .font(AppTypography.callout)
                            .foregroundStyle(AppColors.inkSoft)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .appCard(padding: AppSpacing.md)
        }
    }

    private func plan(_ state: SubscriptionState) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            HStack {
                Text(state.displayName)
                    .font(AppTypography.headline)
                    .foregroundStyle(AppColors.ink)
                Spacer(minLength: 0)
                AppBadge(
                    text: SubscriptionCopy.status(state),
                    tint: state.status == "active" || state.isFree ? AppColors.teal : AppColors.warning,
                    fill: state.status == "active" || state.isFree ? AppColors.tealSoft : AppColors.warningSoft
                )
            }
            if let line = SubscriptionCopy.renewal(state) {
                Text(line)
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.inkSoft)
            }
        }
    }

    private var credits: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text("رصيد أنيس")
                    .font(AppTypography.bodyEmphasis)
                    .foregroundStyle(AppColors.ink)
                Text(creditsNote)
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.inkSoft)
                    .arabicText()
            }
            Spacer(minLength: AppSpacing.sm)
            if let balance = entitlements.credits, balance.usable || balance.balance > 0 {
                Text(SubscriptionCopy.credits(balance.balance))
                    .font(AppTypography.bodyEmphasis)
                    .foregroundStyle(balance.usable ? AppColors.teal : AppColors.inkFaint)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var creditsNote: String {
        guard let balance = entitlements.credits, balance.usable else {
            let names = entitlements.catalogue?.plans
                .filter { $0.monthlyCredits > 0 }
                .map(\.displayName) ?? []
            return names.isEmpty
                ? "الرصيد متاح في الخطط المدفوعة"
                : "الرصيد متاح في \(names.joined(separator: " و"))"
        }
        if let end = balance.periodEnd {
            return "مشترك بين كل أطفالك، ويتجدد في \(end.arabicLongDate)"
        }
        return "مشترك بين كل أطفالك"
    }

    private func children(_ state: SubscriptionState) -> some View {
        HStack {
            Text("الأطفال النشطون")
                .font(AppTypography.bodyEmphasis)
                .foregroundStyle(AppColors.ink)
            Spacer(minLength: 0)
            Text(SubscriptionCopy.activeChildren(state))
                .font(AppTypography.bodyEmphasis)
                .foregroundStyle(state.choiceNeeded ? AppColors.warning : AppColors.teal)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func actions(_ state: SubscriptionState) -> some View {
        VStack(spacing: AppSpacing.sm) {
            if state.choiceNeeded {
                Button("اختيار الأطفال النشطين") { open(.activeChildren) }
                    .buttonStyle(.appSecondary)
            }
            if state.isFree {
                Button("عرض الخطط") { open(.plans) }
                    .buttonStyle(.appPrimary)
            } else {
                HStack(spacing: AppSpacing.sm) {
                    Button("سجلّ الرصيد") { open(.history) }
                        .buttonStyle(.appSecondary)
                    Button("إدارة الاشتراك") { open(nil) }
                        .buttonStyle(.appSecondary)
                }
            }
        }
        .padding(.top, AppSpacing.xs)
    }
}

// MARK: - Locked section (free plan)

/// A dashboard section the plan does not include. Parent-facing (behind the
/// gate): it names the plan that includes it — from configuration — and
/// offers the plans, behind the gate again. No price.
struct LockedSectionCard: View {
    let title: String
    let message: String
    let onShowPlans: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            SectionHeader(title: title)
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                HStack(alignment: .top, spacing: AppSpacing.sm) {
                    Image(systemName: AppIcons.lock)
                        .font(AppTypography.icon(.small))
                        .foregroundStyle(AppColors.lockedAccent)
                        .accessibilityHidden(true)
                    Text(message)
                        .font(AppTypography.callout)
                        .foregroundStyle(AppColors.inkSoft)
                        .arabicText()
                }
                Button("عرض الخطط", action: onShowPlans)
                    .buttonStyle(.appSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .appCard(padding: AppSpacing.md, fill: AppColors.lockedFill)
        }
    }
}

// MARK: - تقرير الأسبوع

/// The last seven days against the seven before. Figures from the server,
/// worded here; no model wrote any of it.
struct WeeklyReportSection: View {
    let state: ActivityState<WeeklyReport>

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            SectionHeader(title: "تقرير الأسبوع")
            switch state {
            case .loaded(let report):
                content(report)
            case .failed:
                Text("تعذّر تجهيز تقرير الأسبوع الآن. أغلق هذه الصفحة واسحب لوحة التقدم إلى الأسفل للمحاولة مرة أخرى.")
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.inkSoft)
                    .arabicText()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .appCard(padding: AppSpacing.md)
            default:
                ProgressView().tint(AppColors.teal)
                    .frame(maxWidth: .infinity)
                    .appCard(padding: AppSpacing.md)
            }
        }
    }

    @ViewBuilder
    private func content(_ report: WeeklyReport) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            Text(WeeklyReportCopy.period(report))
                .font(AppTypography.caption)
                .foregroundStyle(AppColors.inkSoft)

            if report.minutes == 0 && report.activities == 0 {
                Text("لا نشاط في هذه الأيام السبعة بعد. أي نشاط يكمله طفلك سيظهر هنا.")
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.inkSoft)
                    .arabicText()
            } else {
                totals(report)
                let practised = report.modules.filter { $0.attempts > 0 || $0.previousAttempts > 0 }
                if !practised.isEmpty {
                    Divider().overlay(AppColors.border)
                    ForEach(practised) { module in
                        ModuleWeekRow(module: module)
                    }
                }
                let highlights = WeeklyReportCopy.highlights(report)
                if !highlights.isEmpty {
                    Divider().overlay(AppColors.border)
                    ForEach(highlights, id: \.self) { line in
                        HStack(alignment: .firstTextBaseline, spacing: AppSpacing.sm) {
                            Image(systemName: AppIcons.check)
                                .font(AppTypography.icon(.small))
                                .foregroundStyle(AppColors.teal)
                                .accessibilityHidden(true)
                            Text(line)
                                .font(AppTypography.callout)
                                .foregroundStyle(AppColors.ink)
                                .arabicText()
                        }
                    }
                }
            }
            Text("يُحسب التقرير من نشاط طفلك في التطبيق، دون كتابة آلية.")
                .font(AppTypography.caption)
                .foregroundStyle(AppColors.inkFaint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(padding: AppSpacing.md)
    }

    private func totals(_ report: WeeklyReport) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            totalRow(
                title: "وقت التعلم",
                value: report.minutes.arabicMinutes,
                change: WeeklyReportCopy.minutesChange(report)
            )
            totalRow(
                title: "أيام النشاط",
                value: "\(report.activeDays.arabicCount) من 7".bidiIsolated,
                change: WeeklyReportCopy.daysChange(report)
            )
            totalRow(
                title: "الأنشطة المكتملة",
                value: report.activities.arabicCount,
                change: WeeklyReportCopy.activitiesChange(report)
            )
        }
    }

    private func totalRow(title: String, value: String, change: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.ink)
                Spacer(minLength: AppSpacing.sm)
                Text(value)
                    .font(AppTypography.bodyEmphasis)
                    .foregroundStyle(AppColors.ink)
            }
            Text(change)
                .font(AppTypography.caption)
                .foregroundStyle(AppColors.inkSoft)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ModuleWeekRow: View {
    let module: ModuleWeek

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            if let learning = LearningModule(rawValue: module.module) {
                ModuleIllustration(module: learning)
                    .frame(width: 26, height: 24)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(WeeklyReportCopy.moduleName(module.module))
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.ink)
                Text(WeeklyReportCopy.attempts(module))
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.inkSoft)
            }
            Spacer(minLength: AppSpacing.sm)
            if let score = WeeklyReportCopy.score(module) {
                Text(score)
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.ink)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Wording

/// How the weekly figures read. Pure, so it is tested without a screen.
enum WeeklyReportCopy {

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = AppLocale.locale
        formatter.calendar = AppLocale.calendar
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let dayMonth: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = AppLocale.locale
        formatter.calendar = AppLocale.calendar
        formatter.setLocalizedDateFormatFromTemplate("d MMMM")
        return formatter
    }()

    /// "آخر سبعة أيام: من 12 نوفمبر إلى 18 نوفمبر"
    static func period(_ report: WeeklyReport) -> String {
        guard let start = dayFormatter.date(from: report.start),
              let end = dayFormatter.date(from: report.end) else { return "آخر سبعة أيام" }
        return "آخر سبعة أيام: من \(dayMonth.string(from: start)) إلى \(dayMonth.string(from: end))"
    }

    // After "بـ" the counted noun is genitive: بدقيقتين, بيومين.
    static func minutesChange(_ report: WeeklyReport) -> String {
        change(report.minutes, report.previousMinutes) {
            $0 == 1 ? "دقيقة واحدة"
                : $0.arabicCounted(singular: "دقيقة", dual: "دقيقتين", plural: "دقائق", accusative: "دقيقةً")
        }
    }

    static func daysChange(_ report: WeeklyReport) -> String {
        change(report.activeDays, report.previousActiveDays) {
            $0 == 1 ? "يوم واحد"
                : $0.arabicCounted(singular: "يوم", dual: "يومين", plural: "أيام", accusative: "يومًا")
        }
    }

    static func activitiesChange(_ report: WeeklyReport) -> String {
        change(report.activities, report.previousActivities) {
            $0 == 1 ? "نشاط واحد"
                : $0.arabicCounted(singular: "نشاط", dual: "نشاطين", plural: "أنشطة", accusative: "نشاطًا")
        }
    }

    /// "أكثر بـ13 دقيقة من الأيام السبعة السابقة" · "أقل بـ…" · "مثل…"
    static func change(_ now: Int, _ before: Int, amount: (Int) -> String) -> String {
        let difference = now - before
        if difference == 0 { return "مثل الأيام السبعة السابقة" }
        let more = difference > 0
        let counted = amount(abs(difference))
        // "بيومين" joins the word; before a digit the joining stroke: "بـ13".
        let by = counted.first?.isNumber == true ? "بـ" : "ب"
        return "\(more ? "أكثر" : "أقل") \(by)\(counted) من الأيام السبعة السابقة"
    }

    static func moduleName(_ key: String) -> String {
        LearningModule(rawValue: key)?.title ?? key
    }

    /// "محاولتان هذا الأسبوع · 1 قبله"
    static func attempts(_ module: ModuleWeek) -> String {
        let now = module.attempts == 1
            ? "محاولة واحدة"
            : module.attempts.arabicCounted(singular: "محاولة", dual: "محاولتان", plural: "محاولات", accusative: "محاولةً")
        return "\(now) · \(module.previousAttempts.arabicCount) في الأيام السابقة"
    }

    /// "85% · كان 60%"
    static func score(_ module: ModuleWeek) -> String? {
        guard let now = module.averageScore else { return nil }
        let current = "\(now)%".forcedLTR
        guard let before = module.previousAverageScore else { return current }
        return "\(current) · كان \("\(before)%".forcedLTR)"
    }

    /// One line per activity. When the same activity is both the most
    /// practised and the one that needs practice — a child working hard at
    /// what is hard for them — it is named once, in one sentence, rather than
    /// as two lines that read like a contradiction.
    static func highlights(_ report: WeeklyReport) -> [String] {
        enum Role { case mostPractised, strongest, needsPractice }

        var order: [String] = []
        var roles: [String: [Role]] = [:]
        for (module, role) in [(report.mostPractised, Role.mostPractised),
                               (report.strongest, .strongest),
                               (report.needsPractice, .needsPractice)] {
            guard let module else { continue }
            if roles[module] == nil { order.append(module) }
            roles[module, default: []].append(role)
        }

        return order.map { module in
            let label: String
            switch roles[module] ?? [] {
            case [.mostPractised, .needsPractice]:
                label = "الأكثر ممارسة، ويحتاج إلى مزيد من التدريب"
            case [.mostPractised, .strongest]:
                label = "الأكثر ممارسة والأفضل نتيجة"
            case [.mostPractised]: label = "الأكثر ممارسة"
            case [.strongest]: label = "الأفضل نتيجة"
            default: label = "يحتاج إلى تدريب"
            }
            return "\(label): \(moduleName(module))"
        }
    }
}
