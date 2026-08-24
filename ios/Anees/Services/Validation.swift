import Foundation

/// Form validation with Arabic messages.
///
/// Pure functions, no UI and no I/O, so every rule is unit-testable and the same
/// rule cannot be written twice with two different thresholds. Messages say what
/// is wrong *and* what to do — never a bare "invalid input".
enum Validation {

    /// Minimum password length. Also enforced server-side in Phase 5 — client
    /// validation is a courtesy, never the boundary.
    static let minimumPasswordLength = 8

    // MARK: - Rules

    static func name(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "الرجاء إدخال الاسم" }
        if trimmed.count < 2 { return "الاسم قصير جدًا" }
        return nil
    }

    static func email(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "الرجاء إدخال البريد الإلكتروني" }
        guard isValidEmail(trimmed) else {
            return "صيغة البريد الإلكتروني غير صحيحة"
        }
        return nil
    }

    static func password(_ value: String) -> String? {
        if value.isEmpty { return "الرجاء إدخال كلمة المرور" }
        if value.count < minimumPasswordLength {
            return "كلمة المرور يجب أن تكون \(minimumPasswordLength.arabicCount) أحرف على الأقل"
        }
        return nil
    }

    static func passwordConfirmation(_ confirmation: String, matches password: String) -> String? {
        if confirmation.isEmpty { return "الرجاء تأكيد كلمة المرور" }
        if confirmation != password { return "كلمتا المرور غير متطابقتين" }
        return nil
    }

    static func childName(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "الرجاء إدخال اسم الطفل" }
        if trimmed.count < 2 { return "الاسم قصير جدًا" }
        return nil
    }

    static func childAge(_ value: Int) -> String? {
        guard NewChildDraft.ageRange.contains(value) else {
            let low = NewChildDraft.ageRange.lowerBound.arabicCount
            let high = NewChildDraft.ageRange.upperBound.arabicCount
            return "أنيس مصمم للأعمار من \(low) إلى \(high) سنوات"
        }
        return nil
    }

    // MARK: - Email

    /// Deliberately permissive: one `@`, a non-empty local part, and a dotted
    /// domain with a plausible TLD. Strict RFC 5322 matching rejects addresses
    /// that real mail servers accept, and the only authoritative check is whether
    /// the confirmation email arrives.
    private static func isValidEmail(_ value: String) -> Bool {
        guard !value.contains(" "), value.count <= 254 else { return false }

        let parts = value.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }

        let local = parts[0]
        let domain = parts[1]
        guard !local.isEmpty, local.count <= 64 else { return false }

        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }) else { return false }
        guard let tld = labels.last, tld.count >= 2,
              tld.allSatisfy({ $0.isLetter }) else { return false }

        return true
    }
}
