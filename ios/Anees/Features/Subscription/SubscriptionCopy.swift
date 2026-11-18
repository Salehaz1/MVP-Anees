import Foundation

/// The words on the subscription screens.
///
/// Every number here comes from the server (`GET /plans`) or from the App
/// Store (`displayPrice`), never from this file. What lives here is how to say
/// it: Arabic counted forms that follow the number, "في آخر 7 أيام" for the
/// rolling quotas, and the price always with its period.
enum SubscriptionCopy {

    // MARK: Plan contents

    /// "طفل واحد" · "طفلان" · "حتى 4 أطفال"
    static func childrenLimit(_ count: Int) -> String {
        switch count {
        case 1: return "طفل واحد"
        case 2: return "طفلان"
        default:
            return "حتى " + count.arabicCounted(
                singular: "طفل", dual: "طفلين", plural: "أطفال", accusative: "طفلًا"
            )
        }
    }

    /// "400 وحدة" · "80 وحدة" · "وحدتان"
    static func credits(_ amount: Int) -> String {
        amount == 1
            ? "وحدة واحدة"
            : amount.arabicCounted(singular: "وحدة", dual: "وحدتان", plural: "وحدات", accusative: "وحدةً")
    }

    /// The noun alone, under a number shown on its own line:
    /// 1 وحدة · 2 وحدتان · 5 وحدات · 40 وحدةً · 400 وحدة
    static func creditsNoun(_ amount: Int) -> String {
        let lastTwo = abs(amount) % 100
        switch amount {
        case 2: return "وحدتان"
        default:
            if (3...10).contains(lastTwo) { return "وحدات" }
            if (11...99).contains(lastTwo) { return "وحدةً" }
            return "وحدة"
        }
    }

    /// The rolling window — never "per week" or "per day": a free quota counts
    /// the last N days from now.
    static func rollingWindow(days: Int) -> String {
        switch days {
        case 1: return "آخر \(24.arabicCount) ساعة"
        case 2: return "آخر يومين"
        default:
            return "آخر " + days.arabicCounted(singular: "يوم", dual: "يومين", plural: "أيام", accusative: "يومًا")
        }
    }

    /// "3 فقرات في آخر 7 أيام" · "3 جولات لكل طفل في آخر 24 ساعة"
    static func quota(_ quota: QuotaInfo) -> String {
        let amount: String
        // "واحدة" only for one: 100 reads "100 فقرة", not "100 فقرة واحدة".
        switch (quota.operation, quota.allowance) {
        case ("reading_passage", 1):
            amount = "فقرة واحدة"
        case ("reading_passage", _):
            amount = quota.allowance.arabicCounted(
                singular: "فقرة", dual: "فقرتان", plural: "فقرات", accusative: "فقرةً"
            )
        case ("word_game_round", 1):
            amount = "جولة واحدة"
        case ("word_game_round", _):
            amount = quota.allowance.arabicCounted(
                singular: "جولة", dual: "جولتان", plural: "جولات", accusative: "جولةً"
            )
        default:
            amount = quota.allowance.arabicCount
        }
        let perChild = quota.scope == "child" ? " لكل طفل" : ""
        return "\(amount)\(perChild) في \(rollingWindow(days: quota.windowDays))"
    }

    /// The activity a quota limits, for the line's heading.
    static func quotaSubject(_ quota: QuotaInfo) -> String {
        switch quota.operation {
        case "reading_passage": return "رفيق القراءة"
        case "word_game_round": return "لعبة الكلمات"
        default: return featureName(quota.operation)
        }
    }

    /// The comparison rows, in the order a parent reads them. Features not
    /// listed here (added on the server later) still show, after these.
    static let featureOrder = [
        "reading_companion", "word_game", "pronunciation", "writing_correction",
        "handwriting", "story_creation", "dashboard_ai_summary", "dashboard_advanced",
        "weekly_report",
    ]

    static func featureName(_ key: String) -> String {
        switch key {
        case "reading_companion": return "رفيق القراءة"
        case "word_game": return "لعبة الكلمات"
        case "pronunciation": return "تحسين النطق"
        case "writing_correction": return "تصحيح الكتابة"
        case "handwriting": return "تقييم الخط"
        case "story_creation": return "اصنع قصتك"
        case "dashboard_ai_summary": return "ملخص أنيس الذكي"
        case "dashboard_advanced": return "الأخطاء المتكررة في لوحة التقدم"
        case "weekly_report": return "تقرير الأسبوع"
        default: return "ميزة إضافية"
        }
    }

    // MARK: Prices

    /// "شهريًا" · "سنويًا"
    static func per(_ period: String) -> String {
        period == "annual" ? "سنويًا" : "شهريًا"
    }

    /// "19.99 ر.س شهريًا" — the price is the App Store's localised
    /// `displayPrice`, never one of ours.
    static func price(_ displayPrice: String, period: String) -> String {
        "\(displayPrice.bidiIsolated) \(per(period))"
    }

    /// "7 أيام مجانًا، ثم 19.99 ر.س شهريًا" — shown only when StoreKit says
    /// this Apple account is eligible, and always beneath the billed price.
    static func trial(days: Int, displayPrice: String, period: String) -> String {
        "\(days.arabicDays) مجانًا، ثم \(price(displayPrice, period: period))"
    }

    static func periodName(_ period: String) -> String {
        period == "annual" ? "سنوي" : "شهري"
    }

    /// Apple's required disclosure for auto-renewable subscriptions.
    static let autoRenewTerms = """
    يتجدد الاشتراك تلقائيًا بالسعر نفسه في نهاية كل فترة، ما لم يُلغَ قبل نهايتها بـ 24 ساعة على الأقل. \
    يُدفع المبلغ من حساب Apple عند تأكيد الشراء، ويُخصم التجديد خلال الـ 24 ساعة التي تسبق نهاية الفترة. \
    إذا بدأت تجربة مجانية فإن أي جزء غير مستخدم منها ينتهي عند الاشتراك. \
    يمكنك إدارة الاشتراك أو إلغاؤه في أي وقت من إعدادات حسابك في App Store.
    """

    // MARK: The family's subscription

    static func status(_ state: SubscriptionState) -> String {
        switch state.status {
        case "active": return state.isTrial ? "فترة تجريبية" : "نشط"
        case "grace_period": return "تعذّر التجديد — الوصول مستمر مؤقتًا"
        case "billing_retry": return "تعذّر التجديد"
        default: return "الخطة المجانية"
        }
    }

    /// "يتجدد في 18 ديسمبر 2026" · "ينتهي في …" · the grace deadline.
    static func renewal(_ state: SubscriptionState) -> String? {
        if state.status == "grace_period", let grace = state.graceUntil {
            return "حدّث طريقة الدفع قبل \(grace.arabicLongDate) ليستمر الاشتراك"
        }
        guard let expires = state.expiresAt else { return nil }
        if state.autoRenew == false {
            return "ينتهي في \(expires.arabicLongDate) ولن يتجدد"
        }
        if state.isTrial {
            return "تنتهي التجربة في \(expires.arabicLongDate) ثم يبدأ الاشتراك"
        }
        return "يتجدد في \(expires.arabicLongDate)"
    }

    /// "2 من 2" — active children against the plan's limit.
    static func activeChildren(_ state: SubscriptionState) -> String {
        "\(state.activeCount.arabicCount) من \(state.maxActiveChildren.arabicCount)".bidiIsolated
    }

    static func pausedReason(_ reason: String?) -> String {
        switch reason {
        case "limit_reached": return "أُضيف بعد اكتمال الحد"
        case "plan_change": return "توقّف بعد تغيير الخطة"
        case "parent_choice": return "متوقف باختيارك"
        default: return "متوقف"
        }
    }
}
