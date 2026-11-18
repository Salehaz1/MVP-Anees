import SwiftUI

/// 🗣️ محسن النطق — hear a letter, say it, get scored.
@MainActor
final class PronunciationViewModel: ActivityViewModel {
    @Published private(set) var letters: ActivityState<[String]> = .idle
    @Published private(set) var reference: LetterReference?
    @Published private(set) var result: ActivityState<PronunciationResult> = .idle
    @Published var selectedLetter: String?

    private let api: AneesAPI
    private let childId: String
    /// One Idempotency-Key per recording, kept across retries of it.
    private let evaluateKey = ActionKey()

    init(api: AneesAPI, childId: String) {
        self.api = api
        self.childId = childId
    }

    func loadLetters() async {
        guard letters.value == nil else { return }
        letters = .loading

        let loaded = await attempt { try await api.pronunciationLetters() }
        switch loaded {
        case .success(let value): letters = .loaded(value)
        case .failure(let failure): letters = .failed(failure)
        }
    }

    func select(_ letter: String) async {
        selectedLetter = letter
        result = .idle
        reference = nil

        // A missing reference is not fatal — the letter is on screen and the
        // child can still attempt it, so this failure is swallowed rather than
        // blocking the exercise.
        if case .success(let value) = await attempt({
            try await api.pronunciationReference(letter: letter)
        }) {
            reference = value
        }
    }

    func evaluate(wav: Data) async {
        guard let letter = selectedLetter else { return }
        result = .loading

        let scored = await metered(evaluateKey, fingerprint: "\(letter)|\(wav.actionFingerprint)") { key in
            try await api.evaluatePronunciation(
                childId: childId, targetLetter: letter, wav: wav, idempotencyKey: key
            )
        }
        switch scored {
        case .success(let value): result = .loaded(value)
        case .failure(let failure): result = .failed(failure)
        }
    }

    func tryAgain() {
        result = .idle
    }

    func chooseAnother() {
        selectedLetter = nil
        reference = nil
        result = .idle
    }
}

struct PronunciationView: View {
    @StateObject private var model: PronunciationViewModel
    @StateObject private var recorder = AudioRecorder()
    @StateObject private var speaker = LetterSpeaker()

    init(api: AneesAPI, childId: String) {
        _model = StateObject(
            wrappedValue: PronunciationViewModel(api: api, childId: childId)
        )
    }

    // Adaptive rather than a fixed six columns. On a 320pt-wide iPhone SE six
    // fixed columns give roughly 40pt per cell — under the 44pt touch minimum,
    // and well under what a child can reliably hit. This reflows to five there
    // and keeps six on larger phones.
    private let columns = [GridItem(.adaptive(minimum: 48), spacing: AppSpacing.sm)]

    var body: some View {
        ActivityScaffold(module: .pronunciation, subtitle: "استمع، ثم انطق الحرف") {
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
        .onDisappear {
            speaker.stop()
            recorder.reset()
        }
    }

    // MARK: - Choosing a letter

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
                SectionHeader(title: "اختر حرفًا")
                LazyVGrid(columns: columns, spacing: AppSpacing.sm) {
                    ForEach(letters, id: \.self) { letter in
                        Button {
                            Task { await model.select(letter) }
                        } label: {
                            Text(letter)
                                .font(AppTypography.title)
                                .foregroundStyle(AppColors.pronunciationAccent)
                                .frame(maxWidth: .infinity)
                                .frame(height: AppSpacing.minTouchTarget)
                                .background(
                                    RoundedRectangle(
                                        cornerRadius: AppCornerRadius.md, style: .continuous
                                    )
                                    .fill(AppColors.pronunciationFill)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("حرف \(letter)"))
                    }
                }
            }
        }
    }

    // MARK: - Practising

    @ViewBuilder
    private var practice: some View {
        if let letter = model.selectedLetter {
            VStack(spacing: AppSpacing.lg) {
                Text(letter)
                    .font(AppTypography.letterShowcase)
                    .foregroundStyle(AppColors.pronunciationAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, AppSpacing.md)
                    .background(
                        RoundedRectangle(cornerRadius: AppCornerRadius.xl, style: .continuous)
                            .fill(AppColors.pronunciationFill)
                    )

                listenButton

                switch model.result {
                case .loading:
                    ActivityLoading(message: "نستمع إلى نطقك…")
                case .loaded(let scored):
                    feedback(scored)
                case .failed(let failure):
                    ActivityError(failure: failure) { model.tryAgain() }
                    recordControls
                case .idle:
                    recordControls
                }

                Button("اختر حرفًا آخر") { model.chooseAnother() }
                    .buttonStyle(.appTertiary)
            }
        }
    }

    @ViewBuilder
    private var listenButton: some View {
        if LetterSpeaker.hasArabicVoice {
            Button {
                speaker.speak(model.reference?.speechText ?? model.selectedLetter ?? "")
            } label: {
                HStack(spacing: AppSpacing.sm) {
                    Image(systemName: AppIcons.listen)
                    Text(speaker.isSpeaking ? "يستمع…" : "استمع للمثال")
                }
            }
            .buttonStyle(.appSecondary)
            .disabled(speaker.isSpeaking)
        } else {
            // Arabic speech is a downloadable voice on some devices. Saying so
            // beats a button that silently plays nothing.
            Text("صوت العربية غير مثبت على هذا الجهاز — انظر إلى شكل الحرف وحاول نطقه")
                .font(AppTypography.caption)
                .foregroundStyle(AppColors.inkSoft)
                .multilineTextAlignment(.center)
        }
    }

    @ViewBuilder
    private var recordControls: some View {
        switch recorder.state {
        case .denied:
            // Nothing in-app can grant this, so point at the only place that can.
            VStack(spacing: AppSpacing.sm) {
                FormBanner(
                    message: "نحتاج إذن الميكروفون لسماع نطقك. فعّله من الإعدادات",
                    kind: .info
                )
            }

        case .recording:
            VStack(spacing: AppSpacing.md) {
                LevelMeter(level: recorder.level)
                Button {
                    recorder.stop()
                } label: {
                    HStack(spacing: AppSpacing.sm) {
                        Image(systemName: AppIcons.pause)
                        Text("أوقف التسجيل")
                    }
                }
                .buttonStyle(.appPrimary)
            }

        case .recorded:
            VStack(spacing: AppSpacing.md) {
                Text("سجّلنا نطقك")
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.inkSoft)

                HStack(spacing: AppSpacing.md) {
                    Button("أعد التسجيل") {
                        recorder.reset()
                        Task { await recorder.start() }
                    }
                    .buttonStyle(.appTertiary)

                    Button("قيّم نطقي") {
                        // Read once and the file is deleted immediately —
                        // a child's voice is not kept on the device either.
                        if let wav = recorder.takeRecording() {
                            recorder.reset()
                            Task { await model.evaluate(wav: wav) }
                        }
                    }
                    .buttonStyle(.appPrimary)
                }
            }

        case .idle:
            Button {
                Task { await recorder.start() }
            } label: {
                HStack(spacing: AppSpacing.sm) {
                    Image(systemName: AppIcons.record)
                    Text("سجّل نطقك")
                }
            }
            .buttonStyle(.appPrimary)
        }
    }

    private func feedback(_ scored: PronunciationResult) -> some View {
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

            Button("حاول مرة أخرى") {
                model.tryAgain()
                recorder.reset()
            }
            .buttonStyle(.appPrimary)
        }
        .padding(AppSpacing.md)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.lg, style: .continuous)
                .fill(scored.isCorrect ? AppColors.successSoft : AppColors.warningSoft)
        )
    }
}

/// A live input meter.
///
/// Shows the microphone is hearing something. Without it a child who is too far
/// from the phone records silence and only finds out after the server rejects
/// it.
private struct LevelMeter: View {
    let level: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: AppSpacing.xs) {
            ForEach(0..<12, id: \.self) { index in
                Capsule()
                    .fill(
                        Double(index) / 12 < level
                            ? AppColors.pronunciationAccent
                            : AppColors.border
                    )
                    .frame(width: 6, height: 8 + CGFloat(index % 4) * 8)
            }
        }
        .frame(height: 40)
        // Kept even under Reduce Motion, but instant: the meter's job is to
        // show the microphone is hearing something, and a static bar would stop
        // doing that job entirely rather than doing it more calmly.
        .appAnimation(.easeOut(duration: 0.08), value: level, reduceMotion: reduceMotion)
        .accessibilityHidden(true)
    }
}
