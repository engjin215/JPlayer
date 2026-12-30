import Foundation
import Observation

enum SiteHealthStatus: Sendable, Hashable {
    case untested
    case testing
    case healthy(latencyMs: Int, cardCount: Int)
    case failed(String)
}

@MainActor
@Observable
final class SiteStore {
    static let shared = SiteStore()

    private static let storageKey = "xptv_saved_sites_v2"
    private static let deletedStorageKey = "xptv_deleted_sites_v1"

    var sites: [SiteItem] = []
    var deletedSites: [SiteItem] = []
    var selectedSite: SiteItem?
    var healthMap: [String: SiteHealthStatus] = [:]
    var isCheckingHealth = false

    init() {
        loadSites()
    }

    func loadSites() {
        if let deletedData = UserDefaults.standard.data(forKey: Self.deletedStorageKey),
           let decodedDeleted = try? JSONDecoder().decode([SiteItem].self, from: deletedData) {
            deletedSites = decodedDeleted
        }

        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           var decoded = try? JSONDecoder().decode([SiteItem].self, from: data),
           !decoded.isEmpty {
            if !decoded.contains(where: { $0.api == "csp_kanju82" }),
               !deletedSites.contains(where: { $0.api == "csp_kanju82" }) {
                let kanju = SiteItem(name: "看剧AI", type: 3, api: "csp_kanju82", ext: "bundle://kanju82.js")
                decoded.insert(kanju, at: 0)
            }
            sites = decoded
            selectedSite = decoded.first
            return
        }
        resetToDefault(triggerSync: false)
    }

    func resetToDefault(triggerSync: Bool = true) {
        guard let url = Bundle.main.url(forResource: "default_sites", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let doc = try? JSONDecoder().decode(SitesDocument.self, from: data) else {
            return
        }
        sites = doc.sites
        deletedSites = []
        selectedSite = doc.sites.first
        persist(triggerSync: triggerSync)
    }

    func importJSON(_ jsonText: String, replaceExisting: Bool) throws -> Int {
        let data = Data(jsonText.utf8)
        let incoming: [SiteItem]
        if let doc = try? JSONDecoder().decode(SitesDocument.self, from: data) {
            incoming = doc.sites
        } else {
            incoming = try JSONDecoder().decode([SiteItem].self, from: data)
        }

        if replaceExisting {
            let incomingIds = Set(incoming.map(\.id))
            for old in sites where !incomingIds.contains(old.id) {
                if !deletedSites.contains(where: { $0.id == old.id }) {
                    deletedSites.insert(old, at: 0)
                }
            }
            sites = incoming
        } else {
            var existingIds = Set(sites.map(\.id))
            for item in incoming where !existingIds.contains(item.id) {
                sites.append(item)
                existingIds.insert(item.id)
                deletedSites.removeAll { $0.id == item.id }
            }
        }
        if selectedSite == nil || !sites.contains(where: { $0.id == selectedSite?.id }) {
            selectedSite = sites.first
        }
        persist(triggerSync: true)
        return incoming.count
    }

    func importFromURL(_ urlString: String, replaceExisting: Bool) async throws -> Int {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw URLError(.badURL)
        }
        let (data, _) = try await URLSession.shared.data(from: url)
        let text = String(decoding: data, as: UTF8.self)
        return try importJSON(text, replaceExisting: replaceExisting)
    }

    func removeSite(_ site: SiteItem) {
        sites.removeAll { $0.id == site.id }
        if !deletedSites.contains(where: { $0.id == site.id }) {
            deletedSites.insert(site, at: 0)
        }
        if selectedSite?.id == site.id {
            selectedSite = sites.first
        }
        persist(triggerSync: true)
    }

    func restoreSite(_ site: SiteItem) {
        deletedSites.removeAll { $0.id == site.id }
        if !sites.contains(where: { $0.id == site.id }) {
            sites.insert(site, at: 0)
        }
        if selectedSite == nil {
            selectedSite = site
        }
        persist(triggerSync: true)
    }

    func restoreAllDeletedSites() {
        var existingIds = Set(sites.map(\.id))
        for site in deletedSites where !existingIds.contains(site.id) {
            sites.append(site)
            existingIds.insert(site.id)
        }
        deletedSites.removeAll()
        persist(triggerSync: true)
    }

    func permanentlyDeleteSite(_ site: SiteItem) {
        deletedSites.removeAll { $0.id == site.id }
        persist(triggerSync: true)
    }

    func applySyncedSites(sites: [SiteItem], deletedSites: [SiteItem]) {
        self.sites = sites
        self.deletedSites = deletedSites
        if let current = selectedSite, !sites.contains(where: { $0.id == current.id }) {
            selectedSite = sites.first
        } else if selectedSite == nil {
            selectedSite = sites.first
        }
        persist(triggerSync: false)
    }

    func checkAllSitesHealth() async {
        guard !isCheckingHealth else { return }
        isCheckingHealth = true
        let targets = sites
        for s in targets {
            healthMap[s.id] = .testing
        }

        await withTaskGroup(of: (String, SiteHealthStatus).self) { group in
            let maxConcurrency = 8
            var iterator = targets.makeIterator()
            for _ in 0..<maxConcurrency {
                if let next = iterator.next() {
                    group.addTask { await Self.probeSite(next) }
                }
            }

            for await (siteId, status) in group {
                healthMap[siteId] = status
                if let next = iterator.next() {
                    group.addTask { await Self.probeSite(next) }
                }
            }
        }
        isCheckingHealth = false
    }

    func moveFailedSitesToTrash() -> Int {
        let failedIds = Set(healthMap.compactMap { id, status -> String? in
            if case .failed = status { return id }
            if case .healthy(_, let count) = status, count == 0 { return id }
            return nil
        })
        guard !failedIds.isEmpty else { return 0 }
        let toRemove = sites.filter { failedIds.contains($0.id) }
        for s in toRemove {
            if !deletedSites.contains(where: { $0.id == s.id }) {
                deletedSites.insert(s, at: 0)
            }
        }
        sites.removeAll { failedIds.contains($0.id) }
        if let current = selectedSite, failedIds.contains(current.id) {
            selectedSite = sites.first
        }
        persist(triggerSync: true)
        return toRemove.count
    }

    private static func probeSite(_ site: SiteItem) async -> (String, SiteHealthStatus) {
        let start = Date()
        do {
            let config = try await VodService.shared.getConfig(for: site)
            guard let tab = config.tabs.first else {
                return (site.id, .failed("无分类"))
            }
            let cards = try await VodService.shared.getCards(for: site, tab: tab, page: 1, filters: [:])
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            return (site.id, .healthy(latencyMs: ms, cardCount: cards.list.count))
        } catch {
            return (site.id, .failed(error.localizedDescription))
        }
    }

    private func persist(triggerSync: Bool) {
        if let data = try? JSONEncoder().encode(sites) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
        if let deletedData = try? JSONEncoder().encode(deletedSites) {
            UserDefaults.standard.set(deletedData, forKey: Self.deletedStorageKey)
        }
        if triggerSync {
            GistSyncService.shared.scheduleAutoPush()
        }
    }
}
