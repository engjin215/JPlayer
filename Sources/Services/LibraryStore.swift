import Foundation
import Observation

struct WatchHistoryItem: Codable, Identifiable, Hashable, Sendable {
    var id: String { "\(site.id)|\(card.id)" }
    let site: SiteItem
    let card: VodCard
    var lastEpisodeName: String
    var lastGroupIndex: Int
    var lastTrackIndex: Int
    var positionSeconds: Double
    var durationSeconds: Double
    var updatedAt: Date
}

struct FavoriteItem: Codable, Identifiable, Hashable, Sendable {
    var id: String { "\(site.id)|\(card.id)" }
    let site: SiteItem
    let card: VodCard
    let addedAt: Date
}

struct ShowSkipConfig: Codable, Hashable, Sendable {
    var skipIntroSeconds: Double
    var skipOutroSeconds: Double
}

@MainActor
@Observable
final class LibraryStore {
    static let shared = LibraryStore()

    private static let historyKey = "xptv_watch_history_v1"
    private static let favoritesKey = "xptv_favorites_v1"
    private static let searchHistoryKey = "xptv_search_history_v1"
    private static let skipConfigKey = "xptv_skip_configs_v1"
    private static let maxHistoryCount = 100
    private static let maxSearchHistoryCount = 24

    var history: [WatchHistoryItem] = []
    var favorites: [FavoriteItem] = []
    var searchHistory: [String] = []
    var skipConfigs: [String: ShowSkipConfig] = [:]
    var autoPlayNextEpisode: Bool = true

    init() {
        load()
    }

    func isFavorite(site: SiteItem, card: VodCard) -> Bool {
        let targetId = "\(site.id)|\(card.id)"
        return favorites.contains { $0.id == targetId }
    }

    func toggleFavorite(site: SiteItem, card: VodCard) {
        let targetId = "\(site.id)|\(card.id)"
        if let idx = favorites.firstIndex(where: { $0.id == targetId }) {
            favorites.remove(at: idx)
        } else {
            favorites.insert(FavoriteItem(site: site, card: card, addedAt: Date()), at: 0)
        }
        saveFavorites()
        GistSyncService.shared.scheduleAutoPush()
    }

    func removeFavorite(_ item: FavoriteItem) {
        favorites.removeAll { $0.id == item.id }
        saveFavorites()
        GistSyncService.shared.scheduleAutoPush()
    }

    func recordProgress(
        site: SiteItem,
        card: VodCard,
        episodeName: String,
        groupIndex: Int,
        trackIndex: Int,
        positionSeconds: Double,
        durationSeconds: Double
    ) {
        let item = WatchHistoryItem(
            site: site,
            card: card,
            lastEpisodeName: episodeName,
            lastGroupIndex: groupIndex,
            lastTrackIndex: trackIndex,
            positionSeconds: positionSeconds,
            durationSeconds: durationSeconds,
            updatedAt: Date()
        )
        history.removeAll { $0.id == item.id }
        history.insert(item, at: 0)
        if history.count > Self.maxHistoryCount {
            history = Array(history.prefix(Self.maxHistoryCount))
        }
        saveHistory()
        GistSyncService.shared.scheduleAutoPush()
    }

    func historyItem(site: SiteItem, card: VodCard) -> WatchHistoryItem? {
        let targetId = "\(site.id)|\(card.id)"
        return history.first { $0.id == targetId }
    }

    func removeHistory(_ item: WatchHistoryItem) {
        history.removeAll { $0.id == item.id }
        saveHistory()
        GistSyncService.shared.scheduleAutoPush()
    }

    func clearHistory() {
        history.removeAll()
        saveHistory()
        GistSyncService.shared.scheduleAutoPush()
    }

    func addSearchQuery(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        searchHistory.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        searchHistory.insert(trimmed, at: 0)
        if searchHistory.count > Self.maxSearchHistoryCount {
            searchHistory = Array(searchHistory.prefix(Self.maxSearchHistoryCount))
        }
        saveSearchHistory()
        GistSyncService.shared.scheduleAutoPush()
    }

    func removeSearchQuery(_ query: String) {
        searchHistory.removeAll { $0 == query }
        saveSearchHistory()
        GistSyncService.shared.scheduleAutoPush()
    }

    func clearSearchHistory() {
        searchHistory.removeAll()
        saveSearchHistory()
        GistSyncService.shared.scheduleAutoPush()
    }

    func applySyncedData(
        history: [WatchHistoryItem],
        favorites: [FavoriteItem],
        searchHistory: [String]
    ) {
        self.history = history
        self.favorites = favorites
        self.searchHistory = searchHistory
        saveHistory()
        saveFavorites()
        saveSearchHistory()
    }

    func skipConfig(for showTitle: String) -> ShowSkipConfig {
        skipConfigs[showTitle] ?? ShowSkipConfig(skipIntroSeconds: 0, skipOutroSeconds: 0)
    }

    func setSkipConfig(_ config: ShowSkipConfig, for showTitle: String) {
        if config.skipIntroSeconds <= 0 && config.skipOutroSeconds <= 0 {
            skipConfigs.removeValue(forKey: showTitle)
        } else {
            skipConfigs[showTitle] = config
        }
        if let data = try? JSONEncoder().encode(skipConfigs) {
            UserDefaults.standard.set(data, forKey: Self.skipConfigKey)
        }
    }

    private func load() {
        if let data = UserDefaults.standard.data(forKey: Self.historyKey),
           let decoded = try? JSONDecoder().decode([WatchHistoryItem].self, from: data) {
            history = decoded
        }
        if let data = UserDefaults.standard.data(forKey: Self.favoritesKey),
           let decoded = try? JSONDecoder().decode([FavoriteItem].self, from: data) {
            favorites = decoded
        }
        if let data = UserDefaults.standard.data(forKey: Self.searchHistoryKey),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            searchHistory = decoded
        }
        if let data = UserDefaults.standard.data(forKey: Self.skipConfigKey),
           let decoded = try? JSONDecoder().decode([String: ShowSkipConfig].self, from: data) {
            skipConfigs = decoded
        }
    }

    private func saveHistory() {
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: Self.historyKey)
        }
    }

    private func saveFavorites() {
        if let data = try? JSONEncoder().encode(favorites) {
            UserDefaults.standard.set(data, forKey: Self.favoritesKey)
        }
    }

    private func saveSearchHistory() {
        if let data = try? JSONEncoder().encode(searchHistory) {
            UserDefaults.standard.set(data, forKey: Self.searchHistoryKey)
        }
    }
}
