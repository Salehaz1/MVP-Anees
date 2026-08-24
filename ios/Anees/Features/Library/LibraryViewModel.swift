import Foundation

/// مكتبتي — everything the child has made.
@MainActor
final class LibraryViewModel: ObservableObject {

    /// The filters offered above the list.
    ///
    /// The mockup shows "كل القصص · تعليمية · قصص قصيرة · قصص المفضلة". Two of
    /// those describe attributes the data does not carry — nothing marks a story
    /// "educational" (they all are) or "short" (length follows the child's
    /// level, not a category). Filtering by *topic* is offered instead, which is
    /// a real attribute the child chose themselves.
    enum Filter: Equatable, Identifiable {
        case all
        case favorites
        case topic(String)

        var id: String {
            switch self {
            case .all: return "all"
            case .favorites: return "favorites"
            case .topic(let name): return "topic:\(name)"
            }
        }

        var title: String {
            switch self {
            case .all: return "كل القصص"
            case .favorites: return "المفضلة"
            case .topic(let name): return name
            }
        }
    }

    @Published private(set) var stories: [Story] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published var filter: Filter = .all

    private let api: AneesAPI
    private let childId: String

    init(api: AneesAPI, childId: String) {
        self.api = api
        self.childId = childId
    }

    /// Filters offered for this child's actual library.
    ///
    /// Built from the stories present rather than from the eight possible
    /// topics: offering a filter that returns nothing is a dead end, and a child
    /// who has only written about الصدق should not be shown seven empty chips.
    var availableFilters: [Filter] {
        var filters: [Filter] = [.all]
        if stories.contains(where: \.isFavorite) {
            filters.append(.favorites)
        }
        let topics = Set(stories.compactMap(\.topic)).sorted()
        filters.append(contentsOf: topics.map(Filter.topic))
        return filters
    }

    var visibleStories: [Story] {
        switch filter {
        case .all:
            return stories
        case .favorites:
            return stories.filter(\.isFavorite)
        case .topic(let name):
            return stories.filter { $0.topic == name }
        }
    }

    var isEmpty: Bool { !isLoading && stories.isEmpty && errorMessage == nil }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            // Fetched unfiltered and narrowed on device. The library is capped
            // at fifty, so filtering locally is instant and avoids a round trip
            // every time a chip is tapped.
            stories = try await api.library(childId: childId)
        } catch let error as APIError {
            errorMessage = error.errorDescription
        } catch {
            errorMessage = APIError.offline.errorDescription
        }
    }

    /// Toggles a favourite, updating the row immediately.
    ///
    /// The change is applied locally first so the star responds to the tap, then
    /// reconciled with what the server returns. On failure the optimistic change
    /// is rolled back rather than left showing a state the server rejected.
    func toggleFavorite(_ story: Story) async {
        guard let index = stories.firstIndex(where: { $0.id == story.id }) else { return }
        let previous = stories[index]

        stories[index] = previous.togglingFavorite()

        do {
            let updated = try await api.toggleFavorite(childId: childId, storyId: story.id)
            if let current = stories.firstIndex(where: { $0.id == updated.id }) {
                stories[current] = updated
            }
        } catch {
            stories[index] = previous
            errorMessage = (error as? APIError)?.errorDescription
        }
    }
}

extension Story {
    /// A copy with the favourite flag flipped, for the optimistic update.
    func togglingFavorite() -> Story {
        Story(
            id: id, title: title, content: content, topic: topic,
            character: character, level: level, vocabulary: vocabulary,
            isFavorite: !isFavorite, createdAt: createdAt
        )
    }
}
