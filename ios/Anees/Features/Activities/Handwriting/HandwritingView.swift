import SwiftUI

/// ✏️ مقيم الخط — photograph what you wrote, say which letter it is, get it graded.
///
/// The photo comes first. Which letter the child wrote is asked afterwards
/// rather than detected: the classifier reaches 93.5% on dataset glyphs but is
/// unreliable on photographs, and a wrong detection would score the writing
/// against a letter the child never wrote. Asking costs one tap and makes the
/// score mean what it says.
@MainActor
final class HandwritingViewModel: ActivityViewModel {
    @Published private(set) var letters: ActivityState<[String]> = .idle
    @Published private(set) var result: ActivityState<HandwritingResult> = .idle
    @Published var selectedLetter: String?

    /// The photo being graded, held here rather than in the camera model so it
    /// survives until the round is done and "صورة أخرى" is an explicit choice.
    @Published private(set) var photo: Data?

    private let api: AneesAPI
    private let childId: String
    /// One Idempotency-Key per photo and letter, kept across retries.
    private let evaluateKey = ActionKey()

    init(api: AneesAPI, childId: String) {
        self.api = api
        self.childId = childId
    }

    func loadLetters() async {
        guard letters.value == nil else { return }
        letters = .loading

        let loaded = await attempt { try await api.handwritingLetters() }
        switch loaded {
        case .success(let value): letters = .loaded(value)
        case .failure(let failure): letters = .failed(failure)
        }
    }

    func acceptPhoto(_ jpeg: Data) async {
        photo = jpeg
        selectedLetter = nil
        result = .idle
        // Fetched here rather than when the screen opens: the list is only
        // needed once there is a photo to label, and step one should not
        // depend on the network at all.
        await loadLetters()
    }

    /// Picking the letter is what starts the grading — the photo is already in.
    func select(_ letter: String) async {
        guard let jpeg = photo else { return }
        selectedLetter = letter
        result = .loading

        let scored = await metered(evaluateKey, fingerprint: "\(letter)|\(jpeg.actionFingerprint)") { key in
            try await api.evaluateHandwriting(
                childId: childId, targetLetter: letter, jpeg: jpeg, idempotencyKey: key
            )
        }
        switch scored {
        case .success(let value): result = .loaded(value)
        case .failure(let failure): result = .failed(failure)
        }
    }

    /// Back to the letter question, keeping the photo.
    func chooseAnother() {
        selectedLetter = nil
        result = .idle
    }

    /// Back to the start.
    func retakePhoto() {
        photo = nil
        selectedLetter = nil
        result = .idle
    }
}

struct HandwritingView: View {
    @StateObject private var model: HandwritingViewModel
    @StateObject private var camera = LetterCameraModel()
    /// Which picker is open, if any. Two sources rather than one flag so
    /// "صوّر" and "اختر من الصور" cannot both be true and race each other.
    @State private var pickerSource: LetterImageSource?

    init(api: AneesAPI, childId: String) {
        _model = StateObject(
            wrappedValue: HandwritingViewModel(api: api, childId: childId)
        )
    }

    // Adaptive rather than a fixed six columns. On a 320pt-wide iPhone SE six
    // fixed columns give roughly 40pt per cell — under the 44pt touch minimum,
    // and well under what a child can reliably hit. This reflows to five there
    // and keeps six on larger phones.
    private let columns = [GridItem(.adaptive(minimum: 48), spacing: AppSpacing.sm)]

    var body: some View {
        ActivityScaffold(module: .handwriting, subtitle: "صوّر ما كتبته، ثم اختر الحرف") {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                if model.photo == nil {
                    capture
                } else if model.selectedLetter == nil {
                    askWhichLetter
                } else {
                    outcome
                }
            }
            .padding(.top, AppSpacing.sm)
        }
        #if os(iOS)
        .sheet(item: $pickerSource) { source in
            // A cancelled pick simply never calls back, and the sheet closes
            // with `model.photo` still nil — the screen stays on step one
            // rather than advancing to a letter question with no image.
            LetterCamera(source: source) { image in
                camera.accept(image)
                if let jpeg = camera.captured {
                    camera.clear()
                    Task { await model.acceptPhoto(jpeg) }
                }
            }
            .ignoresSafeArea()
        }
        #endif
    }

    /// Step one: the photo.
    @ViewBuilder
    private var capture: some View {
        VStack(spacing: AppSpacing.md) {
            // The backend refuses blank pages and busy backgrounds, so saying
            // what makes a usable photo is cheaper than being turned away
            // after taking one.
            Text("اكتب الحرف كبيرًا على ورقة بيضاء، وصوّره وحده في ضوء جيد")
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.inkSoft)
                .multilineTextAlignment(.center)
                .arabicText()

            Button {
                pickerSource = .camera
            } label: {
                HStack(spacing: AppSpacing.sm) {
                    Image(systemName: AppIcons.camera)
                    Text("صوّر ما كتبته")
                }
            }
            .buttonStyle(.appPrimary)

            // Photographing on the spot is not always possible — the writing
            // may already be on the camera roll, and the Simulator has no
            // camera at all.
            Button {
                pickerSource = .library
            } label: {
                HStack(spacing: AppSpacing.sm) {
                    Image(systemName: AppIcons.photoLibrary)
                    Text("اختر من الصور")
                }
            }
            .buttonStyle(.appTertiary)
        }
        .frame(maxWidth: .infinity)
    }

    /// Step two: which letter is in the photo.
    @ViewBuilder
    private var askWhichLetter: some View {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
            SectionHeader(title: "أي حرف كتبت؟")
            letterPicker
            Button("صورة أخرى") { model.retakePhoto() }
                .buttonStyle(.appTertiary)
        }
    }

    /// Step three: the grade.
    @ViewBuilder
    private var outcome: some View {
        VStack(spacing: AppSpacing.lg) {
            switch model.result {
            case .loading:
                ActivityLoading(message: "نقيّم خطك…")
            case .loaded(let scored):
                feedback(scored)
            case .failed(let failure):
                ActivityError(failure: failure) { model.chooseAnother() }
            case .idle:
                EmptyView()
            }

            HStack(spacing: AppSpacing.md) {
                Button("حرف آخر") { model.chooseAnother() }
                    .buttonStyle(.appTertiary)
                Button("صورة أخرى") { model.retakePhoto() }
                    .buttonStyle(.appPrimary)
            }
        }
    }

    @ViewBuilder
    private var letterPicker: some View {
        switch model.letters {
        case .idle, .loading:
            ActivityLoading(message: "نجهّز الحروف…")

        case .failed(let failure):
            ActivityError(failure: failure) {
                Task { await model.loadLetters() }
            }

        case .loaded(let letters):
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                SectionHeader(title: "أي حرف ستكتب؟")
                LazyVGrid(columns: columns, spacing: AppSpacing.sm) {
                    ForEach(letters, id: \.self) { letter in
                        Button { Task { await model.select(letter) } } label: {
                            Text(letter)
                                .font(AppTypography.title)
                                .foregroundStyle(AppColors.handwritingAccent)
                                .frame(maxWidth: .infinity)
                                .frame(height: AppSpacing.minTouchTarget)
                                .background(
                                    RoundedRectangle(
                                        cornerRadius: AppCornerRadius.md, style: .continuous
                                    )
                                    .fill(AppColors.handwritingFill)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("حرف \(letter)"))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func feedback(_ scored: HandwritingResult) -> some View {
        VStack(spacing: AppSpacing.md) {
            ScoreBadge(score: scored.score)

            Text(scored.message)
                .font(AppTypography.headline)
                .foregroundStyle(AppColors.ink)
                .multilineTextAlignment(.center)

            Text(scored.hint)
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.inkSoft)
                .multilineTextAlignment(.center)
                .arabicText()

        }
        .padding(AppSpacing.md)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.lg, style: .continuous)
                .fill(scored.grade == "excellent" ? AppColors.successSoft : AppColors.warningSoft)
        )
    }
}
