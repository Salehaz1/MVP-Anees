import SwiftUI

/// ✍️ مصحح الكتابة — the child writes a sentence and gets it corrected.
@MainActor
final class WritingViewModel: ActivityViewModel {
    @Published var text = ""
    @Published private(set) var state: ActivityState<WritingCheck> = .idle

    private let api: AneesAPI
    private let childId: String
    /// One Idempotency-Key per sentence checked, kept across retries.
    private let checkKey = ActionKey()

    init(api: AneesAPI, childId: String) {
        self.api = api
        self.childId = childId
    }

    /// The corrector's own limit, mirrored so the child is stopped by a counter
    /// rather than by a 422 after they finish typing.
    static let maxCharacters = 2000

    var canSubmit: Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty
            && trimmed.count <= Self.maxCharacters
            && !state.isLoading
    }

    func check() async {
        guard canSubmit else { return }
        state = .loading

        let sentence = text
        let result = await metered(checkKey, fingerprint: sentence) { key in
            try await api.checkWriting(childId: childId, text: sentence, idempotencyKey: key)
        }
        switch result {
        case .success(let check): state = .loaded(check)
        case .failure(let failure): state = .failed(failure)
        }
    }

    /// Clears the result but keeps the text, so a child who wants to fix a word
    /// and re-check does not retype the sentence.
    func editAgain() {
        state = .idle
    }

    func startOver() {
        text = ""
        state = .idle
    }
}

struct WritingView: View {
    @StateObject private var model: WritingViewModel
    @FocusState private var isWriting: Bool

    init(api: AneesAPI, childId: String) {
        _model = StateObject(wrappedValue: WritingViewModel(api: api, childId: childId))
    }

    var body: some View {
        ActivityScaffold(module: .writing, subtitle: "اكتب جملة وسنساعدك على تحسينها") {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                switch model.state {
                case .idle:
                    editor
                case .loading:
                    ActivityLoading(message: "نراجع جملتك…")
                case .loaded(let check):
                    result(check)
                case .failed(let failure):
                    editor
                    ActivityError(failure: failure) {
                        Task { await model.check() }
                    }
                }
            }
            .padding(.top, AppSpacing.sm)
        }
        .onAppear { isWriting = true }
    }

    // MARK: - Writing

    private var editor: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            ZStack(alignment: .topLeading) {
                if model.text.isEmpty {
                    Text("اكتب جملتك هنا…")
                        .font(AppTypography.body)
                        .foregroundStyle(AppColors.inkFaint)
                        .padding(.horizontal, AppSpacing.md)
                        .padding(.vertical, AppSpacing.md + 2)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $model.text)
                    .font(AppTypography.body)
                    .foregroundStyle(AppColors.ink)
                    .lineSpacing(AppTypography.lineSpacing)
                    // `.trailing` looks wrong here and is not. Do not "fix" it
                    // to `.leading` without re-testing on a device.
                    //
                    // The placeholder Text beside it honours the root's RTL
                    // environment, but TextEditor is UIKit-backed and resolves
                    // its alignment in left-to-right terms regardless — so an
                    // empty field put the caret at the far *left* while the
                    // placeholder sat right. `.leading` was tried first and
                    // changed nothing; `.trailing` is what actually puts the
                    // caret at the right edge, where Arabic starts.
                    .multilineTextAlignment(.trailing)
                    .focused($isWriting)
                    .scrollContentBackground(.hidden)
                    .padding(AppSpacing.sm)
                    .frame(minHeight: 160)
            }
            .background(
                RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                    .fill(AppColors.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                    .strokeBorder(AppColors.border, lineWidth: 1.5)
            )

            HStack {
                // Only shown once it matters. A counter present from the first
                // character reads as a limit to worry about rather than help.
                if model.text.count > WritingViewModel.maxCharacters - 200 {
                    Text("\(model.text.count.arabicCount) / \(WritingViewModel.maxCharacters.arabicCount)")
                        .font(AppTypography.caption)
                        .foregroundStyle(
                            model.text.count > WritingViewModel.maxCharacters
                                ? AppColors.error : AppColors.inkSoft
                        )
                }
                Spacer()
            }

            Button {
                isWriting = false
                Task { await model.check() }
            } label: {
                SubmitLabel(title: "صحّح جملتي", isLoading: model.state.isLoading)
            }
            .buttonStyle(.appPrimary(isEnabled: model.canSubmit))
            .disabled(!model.canSubmit)
        }
    }

    // MARK: - Result

    private func result(_ check: WritingCheck) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
            // The server's own feedback line, alone. There was a percentage
            // beside it; the corrector never produces one.
            Text(check.feedback)
                .font(AppTypography.body)
                .foregroundStyle(AppColors.ink)
                .arabicText()
                .frame(maxWidth: .infinity, alignment: .leading)

            // Nothing is shown for a clean sentence beyond the server's own
            // feedback above, which already congratulates the child in the
            // words `spell_checker.py` chose ("ممتاز! جملتك صحيحة بالكامل! 🎉").
            // This used to add a second congratulation of its own, including
            // advice to "try a longer sentence next time" — coaching the
            // corrector never gave and does not measure.
            if !check.errors.isEmpty {
                corrections(check)
            }

            HStack(spacing: AppSpacing.md) {
                Button("عدّل الجملة") { model.editAgain() }
                    .buttonStyle(.appTertiary)
                Button("جملة جديدة") { model.startOver() }
                    .buttonStyle(.appPrimary)
            }
        }
    }

    /// The corrections themselves, and nothing else.
    ///
    /// The rewritten sentence used to sit above these. `spell_checker.py`
    /// never produces one — it was assembled on the server by applying the
    /// corrections back onto the child's text — and handing a child the
    /// finished sentence invites copying it instead of reading why each word
    /// changed.
    private func corrections(_ check: WritingCheck) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            SectionHeader(title: "ما الذي تغيّر؟")

            ForEach(check.errors) { error in
                CorrectionRow(error: error)
            }
        }
    }
}

/// One correction: the word as written, the word as it should be, and why.
///
/// The explanation is the part that teaches. Showing only the replacement would
/// let a child copy the fix without learning the rule.
private struct CorrectionRow: View {
    let error: WritingError

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.sm) {
                Text(error.word)
                    .font(AppTypography.bodyEmphasis)
                    .strikethrough()
                    .foregroundStyle(AppColors.inkFaint)

                Image(systemName: AppIcons.next)
                    .font(AppTypography.icon(.small, weight: .bold))
                    .foregroundStyle(AppColors.inkFaint)

                Text(error.correction)
                    .font(AppTypography.bodyEmphasis)
                    .foregroundStyle(AppColors.success)

                Spacer(minLength: 0)
            }

            if !error.explanation.isEmpty {
                Text(error.explanation)
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.inkSoft)
                    .arabicText()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(padding: AppSpacing.md)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(
            "\(error.word) تصحيحها \(error.correction). \(error.explanation)"
        ))
    }
}
