import SwiftUI

/// 📖 رفيق القراءة — read a passage, then answer questions about it.
@MainActor
final class ReadingViewModel: ActivityViewModel {

    enum Stage: Equatable {
        case reading
        case answering
        case results
    }

    @Published private(set) var stage: Stage = .reading
    @Published private(set) var passage: ActivityState<ReadingPassage> = .idle
    @Published private(set) var questions: ActivityState<[ReadingQuestion]> = .idle
    @Published private(set) var result: ActivityState<ReadingResult> = .idle

    /// question id -> the option the child picked.
    @Published private(set) var answers: [String: String] = [:]
    @Published private(set) var index = 0

    private let api: AneesAPI
    private let childId: String
    /// One Idempotency-Key per new passage, and per passage's questions.
    private let passageKey = ActionKey()
    private let questionsKey = ActionKey()
    private var startedAt: Date?

    init(api: AneesAPI, childId: String) {
        self.api = api
        self.childId = childId
    }

    var items: [ReadingQuestion] { questions.value ?? [] }
    var current: ReadingQuestion? {
        items.indices.contains(index) ? items[index] : nil
    }
    var isLastQuestion: Bool { index >= items.count - 1 }

    var answeredCurrent: Bool {
        guard let current else { return false }
        return answers[current.id] != nil
    }

    var progress: Double {
        items.isEmpty ? 0 : Double(index) / Double(items.count)
    }

    func loadPassage() async {
        passage = .loading
        startedAt = .now

        let loaded = await metered(passageKey, fingerprint: "passage") { key in
            try await api.generatePassage(childId: childId, idempotencyKey: key)
        }
        switch loaded {
        case .success(let value): passage = .loaded(value)
        case .failure(let failure): passage = .failed(failure)
        }
    }

    func beginQuestions() async {
        guard let storyId = passage.value?.storyId else { return }
        stage = .answering
        questions = .loading

        let loaded = await metered(questionsKey, fingerprint: storyId) { key in
            try await api.readingQuestions(childId: childId, storyId: storyId, idempotencyKey: key)
        }
        switch loaded {
        case .success(let value):
            questions = .loaded(value.questions)
        case .failure(let failure):
            questions = .failed(failure)
        }
    }

    /// Records a choice. Nothing is graded here — the server holds the key.
    func choose(_ option: String) {
        guard let current else { return }
        answers[current.id] = option
    }

    func advance() async {
        if isLastQuestion {
            await submit()
        } else {
            index += 1
        }
    }

    func back() {
        // Backwards is allowed: comprehension questions reward rereading, and
        // locking a child out of a question they want to reconsider teaches
        // them to rush.
        index = max(0, index - 1)
    }

    private func submit() async {
        guard let storyId = passage.value?.storyId else { return }
        stage = .results
        result = .loading

        let payload = answers.map { ReadingAnswer(questionId: $0.key, selected: $0.value) }
        let seconds = startedAt.map { Int(Date.now.timeIntervalSince($0)) }

        let submitted = await attempt {
            try await api.completeReading(
                childId: childId, storyId: storyId,
                answers: payload, durationSeconds: seconds
            )
        }
        switch submitted {
        case .success(let value): result = .loaded(value)
        case .failure(let failure): result = .failed(failure)
        }
    }

    func readAnother() async {
        stage = .reading
        questions = .idle
        result = .idle
        answers = [:]
        index = 0
        await loadPassage()
    }

    /// Returns to the passage without losing answers, so a child can check a
    /// detail and come back.
    func rereadPassage() {
        stage = .reading
    }

    /// Returns from the passage to the questions already loaded.
    func resumeQuestions() {
        stage = .answering
    }
}

struct ReadingView: View {
    @StateObject private var model: ReadingViewModel

    init(api: AneesAPI, childId: String) {
        _model = StateObject(wrappedValue: ReadingViewModel(api: api, childId: childId))
    }

    var body: some View {
        ActivityScaffold(module: .reading, subtitle: "اقرأ القصة ثم أجب عن الأسئلة") {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                switch model.stage {
                case .reading:   readingStage
                case .answering: answeringStage
                case .results:   resultsStage
                }
            }
            .padding(.top, AppSpacing.sm)
        }
        .task {
            if case .idle = model.passage { await model.loadPassage() }
        }
    }

    // MARK: - Reading

    @ViewBuilder
    private var readingStage: some View {
        switch model.passage {
        case .idle, .loading:
            ActivityLoading(message: "نختار لك قصة…")

        case .failed(let failure):
            ActivityError(failure: failure) {
                Task { await model.loadPassage() }
            }

        case .loaded(let passage):
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                if let title = passage.title, !title.isEmpty {
                    Text(title)
                        .font(AppTypography.title)
                        .foregroundStyle(AppColors.ink)
                }

                Text(passage.content)
                    .font(AppTypography.readingBody)
                    .foregroundStyle(AppColors.ink)
                    .arabicReadingText()

                if !passage.vocabulary.isEmpty {
                    vocabulary(passage.vocabulary)
                }

                Button(model.items.isEmpty ? "أنا جاهز للأسئلة" : "عودة للأسئلة") {
                    Task {
                        if model.items.isEmpty {
                            await model.beginQuestions()
                        } else {
                            model.resumeQuestions()
                        }
                    }
                }
                .buttonStyle(.appPrimary)
            }
        }
    }

    private func vocabulary(_ items: [VocabularyItem]) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            SectionHeader(title: "كلمات قد تكون جديدة")
            ForEach(items) { item in
                HStack(alignment: .top, spacing: AppSpacing.md) {
                    Text(item.word)
                        .font(AppTypography.bodyEmphasis)
                        .foregroundStyle(AppColors.teal)
                    Text(item.meaning)
                        .font(AppTypography.callout)
                        .foregroundStyle(AppColors.inkSoft)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(AppSpacing.md)
                .background(
                    RoundedRectangle(cornerRadius: AppCornerRadius.md, style: .continuous)
                        .fill(AppColors.tealSoft)
                )
            }
        }
    }

    // MARK: - Answering

    @ViewBuilder
    private var answeringStage: some View {
        switch model.questions {
        case .idle, .loading:
            ActivityLoading(message: "نجهّز الأسئلة…")

        case .failed(let failure):
            ActivityError(failure: failure) {
                Task { await model.beginQuestions() }
            }

        case .loaded:
            if let question = model.current {
                VStack(alignment: .leading, spacing: AppSpacing.lg) {
                    VStack(alignment: .leading, spacing: AppSpacing.sm) {
                        HStack {
                            Text("السؤال \((model.index + 1).arabicCount) من \(model.items.count.arabicCount)")
                                .font(AppTypography.caption)
                                .foregroundStyle(AppColors.inkSoft)
                            Spacer()
                            Button("اقرأ القصة") { model.rereadPassage() }
                                .font(AppTypography.caption)
                                .foregroundStyle(AppColors.teal)
                        }
                        AppProgressBar(progress: model.progress)
                    }

                    Text(question.question)
                        .font(AppTypography.headline)
                        .foregroundStyle(AppColors.ink)
                        .arabicText()

                    VStack(spacing: AppSpacing.sm) {
                        ForEach(question.options, id: \.self) { option in
                            // Selected only — never correct or wrong. The key
                            // is not on the device, and showing a verdict here
                            // would mean the client had it.
                            AnswerOption(
                                text: option,
                                state: model.answers[question.id] == option ? .selected : .idle
                            ) {
                                model.choose(option)
                            }
                        }
                    }

                    HStack(spacing: AppSpacing.md) {
                        if model.index > 0 {
                            Button("السابق") { model.back() }
                                .buttonStyle(.appTertiary)
                        }
                        Button(model.isLastQuestion ? "أنهِ" : "التالي") {
                            Task { await model.advance() }
                        }
                        .buttonStyle(.appPrimary(isEnabled: model.answeredCurrent))
                        .disabled(!model.answeredCurrent)
                    }
                }
            }
        }
    }

    // MARK: - Results

    @ViewBuilder
    private var resultsStage: some View {
        switch model.result {
        case .idle, .loading:
            ActivityLoading(message: "نصحّح إجاباتك…")

        case .failed(let failure):
            ActivityError(failure: failure) {
                Task { await model.advance() }
            }

        case .loaded(let result):
            VStack(spacing: AppSpacing.lg) {
                ScoreBadge(
                    score: result.score,
                    caption: "\(result.questionsCorrect.arabicCount) من \(result.questionsTotal.arabicCount) إجابات صحيحة"
                )

                Text(result.feedback)
                    .font(AppTypography.headline)
                    .foregroundStyle(AppColors.ink)
                    .multilineTextAlignment(.center)

                // The answer key appears here and nowhere earlier — only after
                // the child has committed.
                VStack(alignment: .leading, spacing: AppSpacing.md) {
                    SectionHeader(title: "مراجعة الإجابات")
                    ForEach(result.review) { item in
                        ReviewRow(review: item)
                    }
                }

                Button("اقرأ قصة أخرى") { Task { await model.readAnother() } }
                    .buttonStyle(.appPrimary)
            }
        }
    }
}

private struct ReviewRow: View {
    let review: AnswerReview

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(alignment: .top, spacing: AppSpacing.sm) {
                Image(systemName: review.isCorrect ? AppIcons.correct : AppIcons.tryAgain)
                    .foregroundStyle(review.isCorrect ? AppColors.success : AppColors.warning)
                Text(review.question)
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.ink)
                    .arabicText()
            }

            if !review.isCorrect {
                HStack(spacing: AppSpacing.sm) {
                    Text(review.selected.isEmpty ? "بدون إجابة" : review.selected)
                        .strikethrough()
                        .foregroundStyle(AppColors.inkFaint)
                    Text(review.correctAnswer)
                        .foregroundStyle(AppColors.success)
                }
                .font(AppTypography.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(padding: AppSpacing.md)
        .accessibilityElement(children: .combine)
    }
}
