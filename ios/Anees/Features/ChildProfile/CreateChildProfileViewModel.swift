import Foundation

/// Drives the three-step child profile flow: details → avatar → level.
///
/// One view model across all three steps rather than one each, because they build
/// a single `NewChildDraft` and the user can move backwards. Splitting it would
/// mean threading the partial draft between three objects.
@MainActor
final class CreateChildProfileViewModel: FormViewModel {

    enum Step: Int, CaseIterable {
        case details
        case avatar
        case level

        var title: String {
            switch self {
            case .details: return "من سيتعلم؟"
            case .avatar: return "اختر شخصيتك"
            case .level: return "ما مستواك؟"
            }
        }

        var subtitle: String {
            switch self {
            case .details: return "أخبرنا عن طفلك لنجهّز المحتوى المناسب له"
            case .avatar: return "ستظهر هذه الشخصية في ملف طفلك"
            case .level: return "يمكنك تغيير المستوى في أي وقت لاحقًا"
            }
        }
    }

    @Published var draft = NewChildDraft()
    @Published private(set) var step: Step = .details

    /// True when this is the parent's first child, which removes the ability to
    /// cancel — there is nowhere to go back to.
    let isFirstChild: Bool

    private let session: AppSession

    init(session: AppSession, isFirstChild: Bool) {
        self.session = session
        self.isFirstChild = isFirstChild
    }

    var isLastStep: Bool { step == .level }

    var progress: Double {
        Double(step.rawValue + 1) / Double(Step.allCases.count)
    }

    /// Advances if the current step validates. Returns false when it did not, so
    /// the view can leave the animation alone.
    @discardableResult
    func advance() -> Bool {
        guard validateCurrentStep() else { return false }
        guard let next = Step(rawValue: step.rawValue + 1) else { return false }
        step = next
        return true
    }

    func goBack() {
        clearErrors()
        guard let previous = Step(rawValue: step.rawValue - 1) else { return }
        step = previous
    }

    func finish() async {
        guard validateCurrentStep() else { return }
        await submit {
            try await session.createChild(draft)
        }
    }

    private func validateCurrentStep() -> Bool {
        switch step {
        case .details:
            var errors: [String: String] = [:]
            errors["name"] = Validation.childName(draft.name)
            errors["age"] = Validation.childAge(draft.age)
            fieldErrors = errors.compactMapValues { $0 }
            return fieldErrors.isEmpty
        case .avatar, .level:
            // Both are pickers with a valid default, so they cannot be empty.
            return true
        }
    }
}
