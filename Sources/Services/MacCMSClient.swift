import Foundation

/// Client for standard MacCMS (`type: 1`) JSON VOD APIs (`/api.php/provide/vod/`).
enum MacCMSClient {
    struct CMSListResponse: Decodable {
        let `class`: [CMSCategory]?
        let list: [CMSVodItem]?
    }

    struct CMSCategory: Decodable {
        let typeId: String
        let typeName: String

        enum CodingKeys: String, CodingKey {
            case typeId = "type_id"
            case typeName = "type_name"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let s = try? container.decode(String.self, forKey: .typeId) {
                typeId = s
            } else if let i = try? container.decode(Int.self, forKey: .typeId) {
                typeId = String(i)
            } else {
                typeId = ""
            }
            typeName = (try? container.decode(String.self, forKey: .typeName)) ?? ""
        }
    }

    struct CMSVodItem: Decodable {
        let vodId: String
        let vodName: String
        let vodPic: String
        let vodRemarks: String
        let vodTime: String
        let vodPlayFrom: String
        let vodPlayUrl: String

        enum CodingKeys: String, CodingKey {
            case vodId = "vod_id"
            case vodName = "vod_name"
            case vodPic = "vod_pic"
            case vodRemarks = "vod_remarks"
            case vodTime = "vod_time"
            case vodPlayFrom = "vod_play_from"
            case vodPlayUrl = "vod_play_url"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let s = try? container.decode(String.self, forKey: .vodId) {
                vodId = s
            } else if let i = try? container.decode(Int.self, forKey: .vodId) {
                vodId = String(i)
            } else {
                vodId = UUID().uuidString
            }
            vodName = (try? container.decode(String.self, forKey: .vodName)) ?? ""
            vodPic = (try? container.decode(String.self, forKey: .vodPic)) ?? ""
            vodRemarks = (try? container.decode(String.self, forKey: .vodRemarks)) ?? ""
            vodTime = (try? container.decode(String.self, forKey: .vodTime)) ?? ""
            vodPlayFrom = (try? container.decode(String.self, forKey: .vodPlayFrom)) ?? ""
            vodPlayUrl = (try? container.decode(String.self, forKey: .vodPlayUrl)) ?? ""
        }
    }

    static func getConfig(apiURL: String) async throws -> AppConfig {
        let url = try buildURL(base: apiURL, query: [URLQueryItem(name: "ac", value: "list")])
        let resp = try await fetchJSON(url: url)
        var tabs = (resp.class ?? []).map { cat in
            TabItem(name: cat.typeName, ext: .object(["t": .string(cat.typeId)]))
        }
        if tabs.isEmpty {
            tabs = [TabItem(name: "最新", ext: .object(["t": .string("")]))]
        }
        return AppConfig(ver: 1, title: nil, site: apiURL, tabs: tabs)
    }

    static func getCards(apiURL: String, tab: TabItem, page: Int) async throws -> CardsResponse {
        var items = [
            URLQueryItem(name: "ac", value: "detail"),
            URLQueryItem(name: "pg", value: String(page))
        ]
        if let t = tab.ext?.objectValue["t"]?.stringValue, !t.isEmpty {
            items.append(URLQueryItem(name: "t", value: t))
        }
        let url = try buildURL(base: apiURL, query: items)
        let resp = try await fetchJSON(url: url)
        return CardsResponse(list: mapCards(resp.list ?? []))
    }

    static func getTracks(apiURL: String, card: VodCard) async throws -> TracksResponse {
        let extObj = card.ext?.objectValue ?? [:]
        var playFrom = extObj["vod_play_from"]?.stringValue ?? ""
        var playUrl = extObj["vod_play_url"]?.stringValue ?? ""

        if playUrl.isEmpty {
            let url = try buildURL(base: apiURL, query: [
                URLQueryItem(name: "ac", value: "detail"),
                URLQueryItem(name: "ids", value: card.vodId)
            ])
            let resp = try await fetchJSON(url: url)
            if let first = resp.list?.first {
                playFrom = first.vodPlayFrom
                playUrl = first.vodPlayUrl
            }
        }

        let groups = parsePlayGroups(from: playFrom, urls: playUrl)
        return TracksResponse(list: groups)
    }

    static func getPlayinfo(track: TrackItem) -> PlayInfo {
        if let url = track.ext?.objectValue["url"]?.stringValue, !url.isEmpty {
            return PlayInfo(urls: [url], headers: nil)
        }
        return PlayInfo(urls: [], headers: nil)
    }

    static func search(apiURL: String, keyword: String, page: Int) async throws -> CardsResponse {
        let url = try buildURL(base: apiURL, query: [
            URLQueryItem(name: "ac", value: "detail"),
            URLQueryItem(name: "wd", value: keyword),
            URLQueryItem(name: "pg", value: String(page))
        ])
        let resp = try await fetchJSON(url: url)
        return CardsResponse(list: mapCards(resp.list ?? []))
    }

    // MARK: - Helpers

    static func parsePlayGroups(from playFrom: String, urls playUrl: String) -> [TrackGroup] {
        let rawSources = playFrom.components(separatedBy: "$$$")
        let rawPlaylists = playUrl.components(separatedBy: "$$$")

        var groups: [TrackGroup] = []
        for (idx, playlist) in rawPlaylists.enumerated() {
            let title = idx < rawSources.count && !rawSources[idx].trimmingCharacters(in: .whitespaces).isEmpty
                ? rawSources[idx].trimmingCharacters(in: .whitespaces)
                : "线路 \(idx + 1)"

            var tracks: [TrackItem] = []
            let episodes = playlist.components(separatedBy: "#")
            for (epIdx, ep) in episodes.enumerated() {
                let trimmed = ep.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let parts = trimmed.components(separatedBy: "$")
                let epName: String
                let epURL: String
                if parts.count >= 2 {
                    epName = parts[0].trimmingCharacters(in: .whitespaces)
                    epURL = parts[1].trimmingCharacters(in: .whitespaces)
                } else {
                    epName = "第\(epIdx + 1)集"
                    epURL = trimmed
                }
                guard !epURL.isEmpty else { continue }
                tracks.append(TrackItem(name: epName, pan: nil, ext: .object(["url": .string(epURL)])))
            }
            if !tracks.isEmpty {
                groups.append(TrackGroup(title: title, tracks: tracks))
            }
        }
        return groups
    }

    private static func mapCards(_ items: [CMSVodItem]) -> [VodCard] {
        items.map { item in
            VodCard(
                vodId: item.vodId,
                vodName: item.vodName,
                vodPic: item.vodPic,
                vodRemarks: item.vodRemarks,
                vodPubdate: item.vodTime,
                ext: .object([
                    "vod_id": .string(item.vodId),
                    "vod_play_from": .string(item.vodPlayFrom),
                    "vod_play_url": .string(item.vodPlayUrl)
                ])
            )
        }
    }

    private static func buildURL(base: String, query: [URLQueryItem]) throws -> URL {
        guard var components = URLComponents(string: base.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw XPTVRuntimeError.scriptLoadFailed("无效的 CMS 接口地址: \(base)")
        }
        var existing = components.queryItems ?? []
        existing.append(contentsOf: query)
        components.queryItems = existing
        guard let url = components.url else {
            throw XPTVRuntimeError.scriptLoadFailed("无法构造 CMS 请求地址: \(base)")
        }
        return url
    }

    private static func fetchJSON(url: URL) async throws -> CMSListResponse {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36",
            forHTTPHeaderField: "User-Agent"
        )
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw XPTVRuntimeError.scriptLoadFailed("CMS 接口返回 HTTP \(http.statusCode)")
        }
        return try JSONDecoder().decode(CMSListResponse.self, from: data)
    }
}
