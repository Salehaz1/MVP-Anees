import SwiftUI

/// مكتبتي — the child's own stories.
struct LibraryView: View {
    @StateObject private var model: LibraryViewModel
    @State private var openStory: Story?

    init(api: AneesAPI, childId: String) {
        _model = StateObject(
            wrappedValue: LibraryViewModel(api: api, childId: childId)
        )
    }

    var body: some View {
        Group {
            if model.isLoading && model.stories.isEmpty {
                LoadingState()
            } else if let message = model.errorMessage, model.stories.isEmpty {
                ErrorState(message: message) {
                    Task { await model.load() }
                }
            } else if model.isEmpty {
                EmptyLibraryState()
            } else {
                list
            }
        }
        .task { await model.load() }
        .sheet(item: $openStory) { story in
            StoryDetailView(story: story) {
                Task { await model.toggleFavorite(story) }
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: AppSpacing.lg) {
            filters

            LazyVStack(spacing: AppSpacing.md) {
                ForEach(model.visibleStories) { story in
                    Button { openStory = story } label: {
                        StoryRow(story: story) {
                            Task { await model.toggleFavorite(story) }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            if model.visibleStories.isEmpty {
                Text("لا توجد قصص في هذا التصنيف")
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.inkSoft)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, AppSpacing.xl)
            }
        }
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: AppSpacing.sm) {
                ForEach(model.availableFilters) { option in
                    AppChip(title: option.title, isSelected: model.filter == option) {
                        model.filter = option
                    }
                }
            }
            // The chips are inset then padded back out so the row can scroll
            // edge to edge without the first chip touching the screen margin.
            .padding(.horizontal, 2)
        }
    }
}

// MARK: - Row

private struct StoryRow: View {
    let story: Story
    let onToggleFavorite: () -> Void

    var body: some View {
        HStack(spacing: AppSpacing.md) {
            // A tinted glyph rather than an illustration. The mockup shows
            // per-story artwork; nothing generates it, and a placeholder image
            // repeated down the list reads worse than a coloured mark that at
            // least distinguishes topics.
            ZStack {
                RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                    .fill(AppColors.storyFill)
                    .frame(width: 56, height: 56)
                Image(systemName: AppIcons.story)
                    .font(AppTypography.icon(.control))
                    .foregroundStyle(AppColors.storyAccent)
            }

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text(story.displayTitle)
                    .font(AppTypography.bodyEmphasis)
                    .foregroundStyle(AppColors.ink)
                    .lineLimit(2)

                HStack(spacing: AppSpacing.sm) {
                    if let topic = story.topic {
                        AppBadge(text: topic)
                    }
                    if let character = story.character {
                        Text(character)
                            .font(AppTypography.caption)
                            .foregroundStyle(AppColors.inkSoft)
                    }
                }
            }

            Spacer(minLength: 0)

            Button(action: onToggleFavorite) {
                Image(systemName: story.isFavorite ? "heart.fill" : "heart")
                    .font(AppTypography.icon(.large, weight: .regular))
                    .foregroundStyle(story.isFavorite ? AppColors.coral : AppColors.inkFaint)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(
                story.isFavorite ? "إزالة من المفضلة" : "إضافة إلى المفضلة"
            ))
        }
        .appCard(padding: AppSpacing.md)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Detail

/// The reading view.
///
/// This is where `AppTypography.readingBody` and `readingLineSpacing` earn their
/// place: long-form Arabic at body size with default leading has stacked harakat
/// colliding between lines, which is precisely the text a child is trying to
/// decode.
struct StoryDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let story: Story
    let onToggleFavorite: () -> Void

    @State private var isFavorite: Bool

    init(story: Story, onToggleFavorite: @escaping () -> Void) {
        self.story = story
        self.onToggleFavorite = onToggleFavorite
        _isFavorite = State(initialValue: story.isFavorite)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                header

                Text(story.content)
                    .font(AppTypography.readingBody)
                    .foregroundStyle(AppColors.ink)
                    .arabicReadingText()

                if !story.vocabulary.isEmpty {
                    glossary
                }
            }
            .padding(AppSpacing.screenMargin)
        }
        .background(AppColors.background)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            HStack {
                Button { dismiss() } label: { Image(systemName: AppIcons.close) }
                    .buttonStyle(.appIcon(tint: AppColors.inkSoft))
                    .accessibilityLabel(Text("إغلاق"))

                Spacer()

                Button {
                    isFavorite.toggle()
                    onToggleFavorite()
                } label: {
                    Image(systemName: isFavorite ? "heart.fill" : "heart")
                }
                .buttonStyle(.appIcon(tint: isFavorite ? AppColors.coral : AppColors.inkFaint))
                .accessibilityLabel(Text(isFavorite ? "إزالة من المفضلة" : "إضافة إلى المفضلة"))
            }

            Text(story.displayTitle)
                .font(AppTypography.title)
                .foregroundStyle(AppColors.ink)

            HStack(spacing: AppSpacing.sm) {
                if let topic = story.topic { AppBadge(text: topic) }
                if let created = story.createdAt {
                    Text(created.arabicShortDate)
                        .font(AppTypography.caption)
                        .foregroundStyle(AppColors.inkSoft)
                }
            }
        }
    }

    /// The glossary, shown after the story rather than beside it.
    ///
    /// A child reads the story first; a sidebar of definitions competes with it
    /// for attention, and on a phone there is no room for one anyway.
    private var glossary: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            SectionHeader(title: "كلمات جديدة")

            VStack(spacing: AppSpacing.sm) {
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
    }
}

// MARK: - States

private struct LoadingState: View {
    var body: some View {
        VStack(spacing: AppSpacing.md) {
            Spacer(minLength: AppSpacing.xxl)
            ProgressView().tint(AppColors.coral)
            Text("نجهّز مكتبتك…")
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.inkSoft)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

/// Shown when the child has not made anything yet.
///
/// Names the action that fills the shelf rather than only stating it is empty —
/// an empty screen with no next step reads as a broken one.
private struct EmptyLibraryState: View {
    var body: some View {
        VStack(spacing: AppSpacing.md) {
            Spacer(minLength: AppSpacing.xxl)

            Text("📚")
                .font(AppTypography.emoji(.illustration))

            Text("مكتبتك فارغة")
                .font(AppTypography.headline)
                .foregroundStyle(AppColors.ink)

            Text("اصنع قصتك الأولى وستظهر هنا")
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.inkSoft)
                .multilineTextAlignment(.center)

            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

private struct ErrorState: View {
    let message: String
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: AppSpacing.md) {
            Spacer(minLength: AppSpacing.xxl)

            FormBanner(message: message, kind: .error)

            Button("حاول مرة أخرى", action: onRetry)
                .buttonStyle(.appTertiary)

            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}
