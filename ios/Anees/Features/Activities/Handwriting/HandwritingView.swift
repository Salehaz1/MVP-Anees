import SwiftUI

/// ✏️ مقيم الخط — write a letter on paper, photograph it, get it graded.
@MainActor
final class HandwritingViewModel: ActivityViewModel {
    @Published private(set) var letters: ActivityState<[String]> = .idle
    @Published private(set) var result: ActivityState<HandwritingResult> = .idle
    @Published var selectedLetter: String?

    private let api: AneesAPI
    private let childId: String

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

    func select(_ letter: String) {
        selectedLetter = letter
        result = .idle
    }

    func evaluate(jpeg: Data) async {
        guard let letter = selectedLetter else { return }
        result = .loading

        let scored = await attempt {
            try await api.evaluateHandwriting(
                childId: childId, targetLetter: letter, jpeg: jpeg
            )
        }
        switch scored {
        case .success(let value): result = .loaded(value)
        case .failure(let failure): result = .failed(failure)
        }
    }

    func tryAgain() { result = .idle }

    func chooseAnother() {
        selectedLetter = nil
        result = .idle
    }
}

struct HandwritingView: View {
    @StateObject private var model: HandwritingViewModel
    @StateObject private var camera = LetterCameraModel()
    @State private var isCapturing = false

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
        ActivityScaffold(module: .handwriting, subtitle: "اكتب الحرف على ورقة وصوّره") {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                if model.selectedLetter == nil {
                    letterPicker
                } else {
                    practice
                }
            }
            .padding(.top, AppSpacing.sm)
        }
        .task { await model.loadLetters() }
        #if os(iOS)
        .sheet(isPresented: $isCapturing) {
            LetterCamera(source: .camera) { image in
                camera.accept(image)
            }
            .ignoresSafeArea()
        }
        #endif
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
                        Button { model.select(letter) } label: {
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
    private var practice: some View {
        if let letter = model.selectedLetter {
            VStack(spacing: AppSpacing.lg) {
                Text(letter)
                    .font(AppTypography.letterShowcase)
                    .foregroundStyle(AppColors.handwritingAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, AppSpacing.md)
                    .background(
                        RoundedRectangle(cornerRadius: AppCornerRadius.xl, style: .continuous)
                            .fill(AppColors.handwritingFill)
                    )

                switch model.result {
                case .loading:
                    ActivityLoading(message: "نقيّم خطك…")
                case .loaded(let scored):
                    feedback(scored)
                case .failed(let failure):
                    ActivityError(failure: failure) { model.tryAgain() }
                    captureControls
                case .idle:
                    captureControls
                }

                Button("اختر حرفًا آخر") { model.chooseAnother() }
                    .buttonStyle(.appTertiary)
            }
        }
    }

    @ViewBuilder
    private var captureControls: some View {
        VStack(spacing: AppSpacing.md) {
            // The rejection band in the backend refuses blank pages and busy
            // backgrounds. Saying what makes a good photo up front is cheaper
            // than the child being turned away after taking one.
            Text("اكتب الحرف كبيرًا على ورقة بيضاء، وصوّره وحده في ضوء جيد")
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.inkSoft)
                .multilineTextAlignment(.center)
                .arabicText()

            if camera.captured != nil {
                HStack(spacing: AppSpacing.md) {
                    Button("صورة أخرى") {
                        camera.clear()
                        isCapturing = true
                    }
                    .buttonStyle(.appTertiary)

                    Button("قيّم خطي") {
                        if let jpeg = camera.captured {
                            camera.clear()
                            Task { await model.evaluate(jpeg: jpeg) }
                        }
                    }
                    .buttonStyle(.appPrimary)
                }
            } else {
                Button {
                    isCapturing = true
                } label: {
                    HStack(spacing: AppSpacing.sm) {
                        Image(systemName: AppIcons.camera)
                        Text("صوّر الحرف")
                    }
                }
                .buttonStyle(.appPrimary)
            }
        }
    }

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

            Button("جرّب مرة أخرى") {
                model.tryAgain()
                camera.clear()
            }
            .buttonStyle(.appPrimary)
        }
        .padding(AppSpacing.md)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.lg, style: .continuous)
                .fill(scored.grade == "excellent" ? AppColors.successSoft : AppColors.warningSoft)
        )
    }
}
