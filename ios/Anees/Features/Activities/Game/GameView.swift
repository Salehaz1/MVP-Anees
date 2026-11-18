import SwiftUI

/// 🎮 لعبة الكلمات — a round of vocabulary questions.
///
/// Nothing about correctness is decided here. The view sends the child's
/// selection and renders what the server says; the score in the summary is the
/// server's count of the rows it recorded, not a tally this screen kept. A
/// client that scored itself would be trivially editable.
@MainActor
final class GameViewModel: ActivityViewModel {

    enum Stage: Equatable {
        case ready
        case playing
        case finished
    }

    @Published private(set) var stage: Stage = .ready
    @Published private(set) var session: ActivityState<GameSession> = .idle
    @Published private(set) var summary: GameSummary?

    @Published private(set) var index = 0
    @Published private(set) var selected: String?
    @Published private(set) var lastAnswer: GameAnswer?
    @Published private(set) var isAnswering = false

    /// A failure *inside* a round — grading one answer, or finishing.
    ///
    /// Kept apart from `session`, which holds the session id and every
    /// question. Putting these in `session` destroyed the round: one dropped
    /// request and the child lost all ten answers, and the error's retry
    /// started a brand-new game rather than repeating what failed.
    @Published private(set) var actionFailure: ActivityFailure?

    /// True when the round is answered and only the completion call failed, so
    /// a retry finishes rather than re-asking the last question.
    private var awaitingCompletion = false

    private let api: AneesAPI
    private let childId: String
    /// One Idempotency-Key per round started, kept across retries.
    private let roundKey = ActionKey()
    private var startedAt: Date?

    init(api: AneesAPI, childId: String) {
        self.api = api
        self.childId = childId
    }

    var questions: [GameQuestion] { session.value?.questions ?? [] }
    var current: GameQuestion? {
        questions.indices.contains(index) ? questions[index] : nil
    }

    var progress: Double {
        questions.isEmpty ? 0 : Double(index) / Double(questions.count)
    }

    var isLastQuestion: Bool { index >= questions.count - 1 }

    func start() async {
        session = .loading
        summary = nil
        index = 0
        selected = nil
        lastAnswer = nil
        actionFailure = nil
        awaitingCompletion = false

        var result = await metered(roundKey, fingerprint: "round") { key in
            try await api.startGame(childId: childId, questionCount: 10, idempotencyKey: key)
        }
        // A round's options are not stored, so the server cannot replay a
        // round whose response was lost; it says so, and a fresh round is
        // started instead (ActionKey has already moved to a new key).
        if case .failure(let failure) = result, failure.code == "already_processed" {
            result = await metered(roundKey, fingerprint: "round") { key in
                try await api.startGame(childId: childId, questionCount: 10, idempotencyKey: key)
            }
        }
        switch result {
        case .success(let started):
            session = .loaded(started)
            // A round the server could not fill is not a game. Say so rather
            // than presenting a one-question quiz.
            stage = started.questions.isEmpty ? .ready : .playing
            if started.questions.isEmpty {
                session = .failed(ActivityFailure(
                    message: "لم نتمكن من تجهيز الأسئلة. حاول بعد قليل",
                    canRetry: true
                ))
            }
            startedAt = .now
        case .failure(let failure):
            session = .failed(failure)
        }
    }

    func answer(_ option: String) async {
        guard let question = current, lastAnswer == nil, !isAnswering else { return }
        guard let sessionId = session.value?.sessionId else { return }

        selected = option
        isAnswering = true
        actionFailure = nil
        defer { isAnswering = false }

        let result = await attempt {
            try await api.answerGame(
                sessionId: sessionId, questionId: question.id, selected: option
            )
        }
        switch result {
        case .success(let outcome):
            lastAnswer = outcome
        case .failure(let failure):
            // The question stays on screen and the round stays loaded, so the
            // child answers it again rather than starting over.
            selected = nil
            actionFailure = failure
        }
    }

    func advance() async {
        lastAnswer = nil
        selected = nil

        if isLastQuestion {
            await finish()
        } else {
            index += 1
        }
    }

    private func finish() async {
        guard let sessionId = session.value?.sessionId else { return }
        let seconds = startedAt.map { Int(Date.now.timeIntervalSince($0)) }
        actionFailure = nil

        let result = await attempt {
            try await api.completeGame(sessionId: sessionId, durationSeconds: seconds)
        }
        switch result {
        case .success(let finished):
            summary = finished
            awaitingCompletion = false
            stage = .finished
        case .failure(let failure):
            // Every answer is already recorded server-side. Losing the round
            // here would throw away a completed game over one failed call.
            awaitingCompletion = true
            actionFailure = failure
        }
    }

    /// Repeats whatever failed, rather than restarting the round.
    func retryAction() async {
        actionFailure = nil
        if awaitingCompletion {
            await finish()
        }
    }

    func playAgain() async {
        stage = .ready
        actionFailure = nil
        awaitingCompletion = false
        await start()
    }
}

struct GameView: View {
    @StateObject private var model: GameViewModel

    init(api: AneesAPI, childId: String) {
        _model = StateObject(wrappedValue: GameViewModel(api: api, childId: childId))
    }

    var body: some View {
        ActivityScaffold(module: .game, subtitle: "اختر المعنى الصحيح") {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                if let failure = model.session.failure {
                    ActivityError(failure: failure) {
                        Task { await model.start() }
                    }
                } else if model.session.isLoading {
                    ActivityLoading(message: "نجهّز الأسئلة…")
                } else {
                    switch model.stage {
                    case .ready:      intro
                    case .playing:    play
                    case .finished:   finished
                    }
                }
            }
            .padding(.top, AppSpacing.sm)
        }
        .task {
            if case .idle = model.session { await model.start() }
        }
    }

    private var intro: some View {
        ActivityEmpty(
            symbol: "🎮",
            title: "جاهز للتحدي؟",
            message: "عشرة أسئلة عن معاني الكلمات",
            actionTitle: "ابدأ",
            action: { Task { await model.start() } }
        )
    }

    // MARK: - Playing

    @ViewBuilder
    private var play: some View {
        if let question = model.current {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                progressHeader

                Text(question.question)
                    .font(AppTypography.headline)
                    .foregroundStyle(AppColors.ink)
                    .arabicText()

                VStack(spacing: AppSpacing.sm) {
                    ForEach(question.options, id: \.self) { option in
                        AnswerOption(
                            text: option,
                            state: state(for: option),
                            isDisabled: model.lastAnswer != nil || model.isAnswering
                        ) {
                            Task { await model.answer(option) }
                        }
                    }
                }

                if let answer = model.lastAnswer {
                    feedback(answer)
                }

                // Shown inside the round, not instead of it. Retrying repeats
                // the call that failed; the questions and the answers already
                // given stay exactly where they were.
                if let failure = model.actionFailure {
                    ActivityError(failure: failure) {
                        Task { await model.retryAction() }
                    }
                }
            }
        }
    }

    private var progressHeader: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack {
                Text("السؤال \((model.index + 1).arabicCount) من \(model.questions.count.arabicCount)")
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.inkSoft)
                Spacer()
            }
            AppProgressBar(progress: model.progress)
        }
    }

    /// The option's visual state.
    ///
    /// Before the server answers, a tapped option is only *selected* — not
    /// correct or wrong. Guessing locally and correcting afterwards would flash
    /// the wrong colour at a child.
    private func state(for option: String) -> AnswerOption.State {
        guard let answer = model.lastAnswer else {
            return model.selected == option ? .selected : .idle
        }
        if option == answer.correctAnswer { return .correct }
        if option == model.selected { return .incorrect }
        return .idle
    }

    private func feedback(_ answer: GameAnswer) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: answer.isCorrect ? AppIcons.correct : AppIcons.tryAgain)
                    .foregroundStyle(answer.isCorrect ? AppColors.success : AppColors.warning)
                Text(answer.isCorrect
                     ? "أحسنت! +\(answer.pointsAwarded.arabicCount) نقاط"
                     : "الإجابة الصحيحة: \(answer.correctAnswer)")
                    .font(AppTypography.bodyEmphasis)
                    .foregroundStyle(AppColors.ink)
            }

            if !answer.explanation.isEmpty {
                Text(answer.explanation)
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.inkSoft)
                    .arabicText()
            }

            Button(model.isLastQuestion ? "أنهِ الجولة" : "السؤال التالي") {
                Task { await model.advance() }
            }
            .buttonStyle(.appPrimary)
        }
        .padding(AppSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.lg, style: .continuous)
                .fill(answer.isCorrect ? AppColors.successSoft : AppColors.warningSoft)
        )
    }

    // MARK: - Finished

    @ViewBuilder
    private var finished: some View {
        if let summary = model.summary {
            VStack(spacing: AppSpacing.lg) {
                // No count, no points, no accuracy. The round is over and the
                // only thing offered is another one: a number at the end turns
                // a word game into a test, and a child who reads "4 / 10" stops
                // playing rather than plays again. The server still records the
                // score — this only declines to put it on the last screen.
                Text(summary.feedback)
                    .font(AppTypography.headline)
                    .foregroundStyle(AppColors.ink)
                    .multilineTextAlignment(.center)

                if !summary.achievementsUnlocked.isEmpty {
                    UnlockedBanner(count: summary.achievementsUnlocked.count)
                }

                Button("جولة أخرى") { Task { await model.playAgain() } }
                    .buttonStyle(.appPrimary)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// Shown when the round unlocked something.
///
/// The backend evaluates achievements on game completion specifically so this
/// can appear at the moment it happened, rather than waiting for the child to
/// wander into the achievements tab.
private struct UnlockedBanner: View {
    let count: Int

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            Text("🏆").font(AppTypography.emoji(.inline))
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text(count == 1 ? "إنجاز جديد!" : "\(count.arabicCount) إنجازات جديدة!")
                    .font(AppTypography.bodyEmphasis)
                    .foregroundStyle(AppColors.ink)
                // Was "افتح إنجازاتي لتراها". إنجازاتي is no longer in the tab
                // bar, so that sent a child looking for a destination that is
                // not there. The unlock is still worth announcing; the
                // directions are not.
                Text(count == 1 ? "أحرزت إنجازًا جديدًا" : "أحرزت إنجازات جديدة")
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.inkSoft)
            }
            Spacer(minLength: 0)
        }
        .padding(AppSpacing.md)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.lg, style: .continuous)
                .fill(AppColors.amberSoft)
        )
    }
}

/// The round's result as a count: "7 / 10" over "إجابات صحيحة".
///
/// The ring is filled by the same fraction, so the shape still reads at a
/// glance, but the figure inside is the one the child was actually asked about.
/// `bidiIsolated` keeps "7 / 10" from being reordered by the surrounding RTL —
/// the slash is a neutral character and bidi will happily move it.
private struct CorrectCountBadge: View {
    let correct: Int
    let total: Int

    private var fraction: Double {
        total > 0 ? Double(correct) / Double(total) : 0
    }

    private var tint: Color {
        if fraction >= 0.85 { return AppColors.success }
        if fraction >= 0.6 { return AppColors.teal }
        return AppColors.warning
    }

    var body: some View {
        VStack(spacing: AppSpacing.xs) {
            ZStack {
                Circle()
                    .stroke(AppColors.backgroundAlt, lineWidth: 10)
                Circle()
                    .trim(from: 0, to: CGFloat(min(max(fraction, 0), 1)))
                    .stroke(tint, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))

                Text("\(correct.arabicCount) / \(total.arabicCount)".bidiIsolated)
                    .font(AppTypography.numeral)
                    .foregroundStyle(AppColors.ink)
            }
            .frame(width: 108, height: 108)

            Text("إجابات صحيحة")
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.inkSoft)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            Text("\(correct.arabicCount) إجابات صحيحة من \(total.arabicCount)")
        )
    }
}
