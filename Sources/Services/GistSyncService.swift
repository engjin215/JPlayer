import Foundation
import Observation

struct JPlayerSyncPayload: Codable, Equatable, Sendable {
    var updatedAt: Date
    var history: [WatchHistoryItem]
    var favorites: [FavoriteItem]
    var searchHistory: [String]
    var sites: [SiteItem]?
    var deletedSites: [SiteItem]?

    func contentEquals(_ other: JPlayerSyncPayload) -> Bool {
        history == other.history
            && favorites == other.favorites
            && searchHistory == other.searchHistory
            && sites == other.sites
            && deletedSites == other.deletedSites
    }
}

@MainActor
@Observable
final class GistSyncService {
    static let shared = GistSyncService()

    private static let tokenKey = "jplayer_gist_token_v1"
    private static let gistIdKey = "jplayer_gist_id_v1"
    private static let lastSyncKey = "jplayer_gist_last_sync_v1"
    private static let syncFilename = "jplayer_sync.json"

    var token: String = ""
    var gistId: String = ""
    var isSyncing = false
    var lastSyncDate: Date?
    var statusMessage: String?
    var lastError: String?

    private var autoPushTask: Task<Void, Never>?
    private var lastAutoPushAt: Date = .distantPast
    private static let minAutoSyncInterval: TimeInterval = 30

    var isConfigured: Bool {
        !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    init() {
        token = UserDefaults.standard.string(forKey: Self.tokenKey) ?? ""
        gistId = UserDefaults.standard.string(forKey: Self.gistIdKey) ?? ""
        lastSyncDate = UserDefaults.standard.object(forKey: Self.lastSyncKey) as? Date
    }

    func saveCredentials(token: String, gistId: String) {
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        self.gistId = gistId.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(self.token, forKey: Self.tokenKey)
        UserDefaults.standard.set(self.gistId, forKey: Self.gistIdKey)
    }

    func clearCredentials() {
        token = ""
        gistId = ""
        lastSyncDate = nil
        statusMessage = nil
        lastError = nil
        UserDefaults.standard.removeObject(forKey: Self.tokenKey)
        UserDefaults.standard.removeObject(forKey: Self.gistIdKey)
        UserDefaults.standard.removeObject(forKey: Self.lastSyncKey)
    }

    func scheduleAutoPush() {
        guard isConfigured else { return }
        autoPushTask?.cancel()
        let elapsed = Date().timeIntervalSince(lastAutoPushAt)
        let waitSeconds = max(5.0, Self.minAutoSyncInterval - elapsed)
        autoPushTask = Task {
            try? await Task.sleep(for: .seconds(waitSeconds))
            guard !Task.isCancelled else { return }
            lastAutoPushAt = Date()
            await syncNow()
        }
    }

    func syncNow() async {
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty else {
            lastError = "请先填写 GitHub Token"
            return
        }
        guard !isSyncing else { return }

        isSyncing = true
        lastError = nil
        statusMessage = "正在同步..."

        do {
            var resolvedGistId = gistId.trimmingCharacters(in: .whitespacesAndNewlines)
            if resolvedGistId.isEmpty {
                if let foundId = try await findExistingGist(token: cleanToken) {
                    resolvedGistId = foundId
                } else {
                    let initial = currentLocalPayload()
                    resolvedGistId = try await createGist(token: cleanToken, payload: initial)
                }
                gistId = resolvedGistId
                UserDefaults.standard.set(resolvedGistId, forKey: Self.gistIdKey)
            }

            let remote = try await fetchGistPayload(token: cleanToken, gistId: resolvedGistId)
            let local = currentLocalPayload()
            let merged = Self.merge(local: local, remote: remote)

            LibraryStore.shared.applySyncedData(
                history: merged.history,
                favorites: merged.favorites,
                searchHistory: merged.searchHistory
            )
            if let syncedSites = merged.sites {
                SiteStore.shared.applySyncedSites(
                    sites: syncedSites,
                    deletedSites: merged.deletedSites ?? []
                )
            }

            if remote == nil || !merged.contentEquals(remote!) {
                try await updateGist(token: cleanToken, gistId: resolvedGistId, payload: merged)
            }

            let now = Date()
            lastSyncDate = now
            UserDefaults.standard.set(now, forKey: Self.lastSyncKey)
            let siteCount = merged.sites?.count ?? SiteStore.shared.sites.count
            statusMessage = "同步成功（站点 \(siteCount) · 历史 \(merged.history.count) · 收藏 \(merged.favorites.count)）"
        } catch {
            lastError = error.localizedDescription
            statusMessage = nil
        }

        isSyncing = false
    }

    // MARK: - Merge Logic

    nonisolated static func merge(local: JPlayerSyncPayload, remote: JPlayerSyncPayload?) -> JPlayerSyncPayload {
        guard let remote else { return local }

        // Merge history: keep newest updatedAt per item id
        var historyMap: [String: WatchHistoryItem] = [:]
        for item in remote.history {
            historyMap[item.id] = item
        }
        for item in local.history {
            if let existing = historyMap[item.id] {
                if item.updatedAt >= existing.updatedAt {
                    historyMap[item.id] = item
                }
            } else {
                historyMap[item.id] = item
            }
        }
        let mergedHistory = Array(
            historyMap.values.sorted { $0.updatedAt > $1.updatedAt }.prefix(100)
        )

        // Merge favorites: union by id, newest addedAt first
        var favMap: [String: FavoriteItem] = [:]
        for item in remote.favorites {
            favMap[item.id] = item
        }
        for item in local.favorites {
            if let existing = favMap[item.id] {
                if item.addedAt >= existing.addedAt {
                    favMap[item.id] = item
                }
            } else {
                favMap[item.id] = item
            }
        }
        let mergedFavs = favMap.values.sorted { $0.addedAt > $1.addedAt }

        // Merge search history: local newest first, then remote unique
        var seenSearch = Set<String>()
        var mergedSearch: [String] = []
        for term in local.searchHistory + remote.searchHistory {
            let key = term.lowercased()
            if !seenSearch.contains(key) {
                seenSearch.insert(key)
                mergedSearch.append(term)
            }
        }
        mergedSearch = Array(mergedSearch.prefix(24))

        // Merge sites & deletedSites:
        // If remote has newer updatedAt, remote's active/deleted classification wins on conflicts;
        // otherwise local wins on conflicts, while unioning any unique sites from both sides.
        let localSites = local.sites ?? []
        let remoteSites = remote.sites ?? []
        let localDeleted = local.deletedSites ?? []
        let remoteDeleted = remote.deletedSites ?? []

        let mergedSites: [SiteItem]
        let mergedDeleted: [SiteItem]
        if localSites.isEmpty && localDeleted.isEmpty && (!remoteSites.isEmpty || !remoteDeleted.isEmpty) {
            mergedSites = remoteSites
            mergedDeleted = remoteDeleted
        } else if remoteSites.isEmpty && remoteDeleted.isEmpty {
            mergedSites = localSites
            mergedDeleted = localDeleted
        } else {
            let preferRemote = remote.updatedAt > local.updatedAt
            let primaryActive = preferRemote ? remoteSites : localSites
            let primaryDeleted = preferRemote ? remoteDeleted : localDeleted
            let secondaryActive = preferRemote ? localSites : remoteSites
            let secondaryDeleted = preferRemote ? localDeleted : remoteDeleted

            var activeList = primaryActive
            var activeIds = Set(activeList.map(\.id))
            var deletedList = primaryDeleted
            var deletedIds = Set(deletedList.map(\.id))

            for s in secondaryActive where !activeIds.contains(s.id) && !deletedIds.contains(s.id) {
                activeList.append(s)
                activeIds.insert(s.id)
            }
            for s in secondaryDeleted where !activeIds.contains(s.id) && !deletedIds.contains(s.id) {
                deletedList.append(s)
                deletedIds.insert(s.id)
            }
            mergedSites = activeList
            mergedDeleted = deletedList
        }

        return JPlayerSyncPayload(
            updatedAt: max(local.updatedAt, remote.updatedAt),
            history: mergedHistory,
            favorites: mergedFavs,
            searchHistory: mergedSearch,
            sites: mergedSites,
            deletedSites: mergedDeleted
        )
    }

    // MARK: - GitHub Gist REST API

    private struct GistListEntry: Decodable {
        let id: String
        let files: [String: GistFileContent]
    }

    private struct GistResponse: Decodable {
        let id: String
        let files: [String: GistFileContent]
    }

    private struct GistFileContent: Decodable {
        let content: String?
    }

    private func currentLocalPayload() -> JPlayerSyncPayload {
        let store = LibraryStore.shared
        let siteStore = SiteStore.shared
        return JPlayerSyncPayload(
            updatedAt: Date(),
            history: store.history,
            favorites: store.favorites,
            searchHistory: store.searchHistory,
            sites: siteStore.sites,
            deletedSites: siteStore.deletedSites
        )
    }

    private func findExistingGist(token: String) async throws -> String? {
        let url = URL(string: "https://api.github.com/gists?per_page=30")!
        let data = try await sendRequest(url: url, method: "GET", token: token, body: nil)
        let list = try JSONDecoder().decode([GistListEntry].self, from: data)
        return list.first(where: { $0.files[Self.syncFilename] != nil })?.id
    }

    private func createGist(token: String, payload: JPlayerSyncPayload) async throws -> String {
        let url = URL(string: "https://api.github.com/gists")!
        let content = try encodePayload(payload)
        let bodyDict: [String: Any] = [
            "description": "JPlayer Sync Data",
            "public": false,
            "files": [
                Self.syncFilename: ["content": content]
            ]
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: bodyDict)
        let data = try await sendRequest(url: url, method: "POST", token: token, body: bodyData)
        let resp = try JSONDecoder().decode(GistResponse.self, from: data)
        return resp.id
    }

    private func fetchGistPayload(token: String, gistId: String) async throws -> JPlayerSyncPayload? {
        let url = URL(string: "https://api.github.com/gists/\(gistId)")!
        let data = try await sendRequest(url: url, method: "GET", token: token, body: nil)
        let resp = try JSONDecoder().decode(GistResponse.self, from: data)
        guard let content = resp.files[Self.syncFilename]?.content,
              let jsonData = content.data(using: .utf8) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(JPlayerSyncPayload.self, from: jsonData)
    }

    private func updateGist(token: String, gistId: String, payload: JPlayerSyncPayload) async throws {
        let url = URL(string: "https://api.github.com/gists/\(gistId)")!
        let content = try encodePayload(payload)
        let bodyDict: [String: Any] = [
            "files": [
                Self.syncFilename: ["content": content]
            ]
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: bodyDict)
        _ = try await sendRequest(url: url, method: "PATCH", token: token, body: bodyData)
    }

    private func encodePayload(_ payload: JPlayerSyncPayload) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(payload)
        return String(decoding: data, as: UTF8.self)
    }

    private func sendRequest(url: URL, method: String, token: String, body: Data?) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 15
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("JPlayer", forHTTPHeaderField: "User-Agent")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let msg = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            if (http.statusCode == 403 || http.statusCode == 429),
               msg.lowercased().contains("rate limit") {
                var hint = "GitHub 同步请求过于频繁，请稍后再试"
                if let resetStr = http.value(forHTTPHeaderField: "X-RateLimit-Reset"),
                   let resetEpoch = TimeInterval(resetStr) {
                    let mins = max(1, Int(ceil((resetEpoch - Date().timeIntervalSince1970) / 60)))
                    hint = "GitHub API 请求次数暂时超限，约 \(mins) 分钟后恢复"
                }
                throw NSError(domain: "GistSync", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: hint])
            }
            throw NSError(
                domain: "GistSync",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "GitHub API 错误 (\(http.statusCode)): \(msg.prefix(120))"]
            )
        }
        return data
    }
}
