import SwiftUI

/// 📚 اصنع قصتك — the child picks a hero and a value, and gets a story.
@MainActor
final class StoryCreateViewModel: ActivityViewModel {
    @Published private(set) var topics: [String] = []
    @Published private(set) var characters: [String] = []
    @Published private(set) var options: ActivityState<Bool> = .idle
    @Published private(set) var story: ActivityState<Story> = .idle

    @Published var topic: String?
    @Published var character: String?

    private let api: AneesAPI
    private let childId: String
    /// One Idempotency-Key per story asked for (topic and character).
    private let storyKey = ActionKey()

    init(api: AneesAPI, childId: String) {
        self.api = api
        self.childId = childId
    }

    var canCreate: Bool {
        topic != nil && character != nil && !story.isLoading
    }

    /// Loads the allowlists from the server rather than hardcoding them.
    ///
    /// The backend rejects anything outside them, and the retrieval corpus is
    /// built around those exact eight topics. A client-side copy would drift
    /// and start offering choices that fail on submit.
    func loadOptions() async {
        guard topics.isEmpty else { return }
        options = .loading

        let loaded = await attempt { () -> ([String], [String]) in
            async let topics = api.storyTopics()
            async let characters = api.storyCharacters()
            return try await (topics, characters)
        }

        switch loaded {
        case .success(let (fetchedTopics, fetchedCharacters)):
            topics = fetchedTopics
            characters = fetchedCharacters
            options = .loaded(true)
        case .failure(let failure):
            options = .failed(failure)
        }
    }

    func create() async {
        guard let topic, let character else { return }
        story = .loading

        let result = await metered(storyKey, fingerprint: "\(topic)|\(character)") { key in
            try await api.createStory(childId: childId, topic: topic, character: character, idempotencyKey: key)
        }
        switch result {
        case .success(let created): story = .loaded(created)
        case .failure(let failure): story = .failed(failure)
        }
    }

    func startOver() {
        story = .idle
        topic = nil
        character = nil
    }
}

struct StoryCreateView: View {
    @StateObject private var model: StoryCreateViewModel

    init(api: AneesAPI, childId: String) {
        _model = StateObject(wrappedValue: StoryCreateViewModel(api: api, childId: childId))
    }

    // Adaptive so "سلحفاة" and "دب" both fit without the row collapsing on a
    // narrow screen.
    private let characterColumns = [GridItem(.adaptive(minimum: 96), spacing: AppSpacing.sm)]

    var body: some View {
        ActivityScaffold(module: .story, subtitle: "اختر البطل والقيمة، ونكتبها معًا") {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                switch model.story {
                case .loading:
                    // Two model calls behind this — the story and its glossary.
                    // Naming the work keeps a multi-second wait legible.
                    ActivityLoading(message: "نكتب قصتك… قد يستغرق هذا لحظات")
                case .loaded(let story):
                    result(story)
                case .idle, .failed:
                    picker
                }
            }
            .padding(.top, AppSpacing.sm)
        }
        .task { await model.loadOptions() }
    }

    // MARK: - Choosing

    @ViewBuilder
    private var picker: some View {
        switch model.options {
        case .loading, .idle:
            ActivityLoading(message: "نجهّز الخيارات…")

        case .failed(let failure):
            ActivityError(failure: failure) {
                Task { await model.loadOptions() }
            }

        case .loaded:
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                VStack(alignment: .leading, spacing: AppSpacing.md) {
                    SectionHeader(title: "عن ماذا تكون القصة؟")
                    FlowingChips(
                        options: model.topics,
                        selection: $model.topic
                    )
                }

                VStack(alignment: .leading, spacing: AppSpacing.md) {
                    SectionHeader(title: "من بطل القصة؟")
                    LazyVGrid(columns: characterColumns, spacing: AppSpacing.sm) {
                        ForEach(model.characters, id: \.self) { name in
                            CharacterTile(
                                name: name,
                                isSelected: model.character == name
                            ) {
                                model.character = name
                            }
                        }
                    }
                }

                if let failure = model.story.failure {
                    ActivityError(failure: failure) {
                        Task { await model.create() }
                    }
                }

                Button {
                    Task { await model.create() }
                } label: {
                    SubmitLabel(title: "اكتب قصتي", isLoading: model.story.isLoading)
                }
                .buttonStyle(.appPrimary(isEnabled: model.canCreate))
                .disabled(!model.canCreate)
            }
        }
    }

    // MARK: - Result

    private func result(_ story: Story) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                Text(story.displayTitle)
                    .font(AppTypography.title)
                    .foregroundStyle(AppColors.ink)

                HStack(spacing: AppSpacing.sm) {
                    if let topic = story.topic { AppBadge(text: topic) }
                    if let character = story.character {
                        AppBadge(
                            text: character,
                            tint: AppColors.storyAccent,
                            fill: AppColors.storyFill
                        )
                    }
                }
            }

            Text(story.content)
                .font(AppTypography.readingBody)
                .foregroundStyle(AppColors.ink)
                .arabicReadingText()

            if !story.vocabulary.isEmpty {
                VStack(alignment: .leading, spacing: AppSpacing.md) {
                    SectionHeader(title: "كلمات جديدة")
                    ForEach(story.vocabulary) { item in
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

            // Saved server-side the moment it was generated, so this only has
            // to say so — there is no "save" action that could fail later.
            Text("حُفظت في مكتبتك 📚")
                .font(AppTypography.caption)
                .foregroundStyle(AppColors.inkSoft)

            Button("اكتب قصة أخرى") { model.startOver() }
                .buttonStyle(.appPrimary)
        }
    }
}

// MARK: - Pieces

/// Wrapping chip row.
///
/// `LazyVGrid` with fixed columns would leave ragged gaps around Arabic labels
/// of very different widths (الصدق against احترام الوالدين). This packs each
/// row to the available width instead.
private struct FlowingChips: View {
    let options: [String]
    @Binding var selection: String?

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            ForEach(rows(), id: \.self) { row in
                HStack(spacing: AppSpacing.sm) {
                    ForEach(row, id: \.self) { option in
                        AppChip(title: option, isSelected: selection == option) {
                            selection = option
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    /// Groups into rows of two. Deliberately simple: the topic list is eight
    /// fixed values, and a measured layout would be more machinery than the
    /// problem needs.
    private func rows() -> [[String]] {
        stride(from: 0, to: options.count, by: 2).map { start in
            Array(options[start..<min(start + 2, options.count)])
        }
    }
}

private struct CharacterTile: View {
    let name: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(name)
                .font(AppTypography.callout)
                .foregroundStyle(isSelected ? AppColors.onBrand : AppColors.ink)
                .frame(maxWidth: .infinity)
                .frame(height: AppSpacing.minTouchTarget)
                .background(
                    RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                        .fill(isSelected ? AppColors.storyAccent : AppColors.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                        .strokeBorder(
                            isSelected ? Color.clear : AppColors.border, lineWidth: 1.5
                        )
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
