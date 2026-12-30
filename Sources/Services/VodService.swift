import Foundation

actor VodService {
    static let shared = VodService()

    private var runtimes: [String: XPTVJSRuntime] = [:]
    private var scriptCache: [String: String] = [:]

    func invalidateCache(for site: SiteItem) {
        runtimes.removeValue(forKey: site.id)
        scriptCache.removeValue(forKey: site.ext)
    }

    func getConfig(for site: SiteItem) async throws -> AppConfig {
        if site.type == 1 {
            return try await MacCMSClient.getConfig(apiURL: site.api)
        }
        let runtime = try await runtime(for: site)
        return try await runtime.getConfig()
    }

    func getCards(
        for site: SiteItem,
        tab: TabItem,
        page: Int,
        filters: [String: String]
    ) async throws -> CardsResponse {
        if site.type == 1 {
            return try await MacCMSClient.getCards(apiURL: site.api, tab: tab, page: page)
        }
        let runtime = try await runtime(for: site)
        var payload = tab.ext?.objectValue ?? [:]
        payload["page"] = .int(page)
        if !filters.isEmpty {
            var filterObj: [String: JSONValue] = [:]
            for (k, v) in filters where !v.isEmpty {
                filterObj[k] = .string(v)
            }
            if !filterObj.isEmpty {
                payload["filters"] = .object(filterObj)
            }
        }
        return try await runtime.getCards(ext: payload)
    }

    func getTracks(for site: SiteItem, card: VodCard) async throws -> TracksResponse {
        if site.type == 1 {
            return try await MacCMSClient.getTracks(apiURL: site.api, card: card)
        }
        let runtime = try await runtime(for: site)
        return try await runtime.getTracks(ext: card.ext)
    }

    func getPlayinfo(for site: SiteItem, track: TrackItem) async throws -> PlayInfo {
        if site.type == 1 {
            return MacCMSClient.getPlayinfo(track: track)
        }
        let runtime = try await runtime(for: site)
        return try await runtime.getPlayinfo(ext: track.ext)
    }

    func search(for site: SiteItem, keyword: String, page: Int = 1) async throws -> CardsResponse {
        if site.type == 1 {
            return try await MacCMSClient.search(apiURL: site.api, keyword: keyword, page: page)
        }
        let runtime = try await runtime(for: site)
        return try await runtime.search(text: keyword, page: page)
    }

    // MARK: - Private

    private func runtime(for site: SiteItem) async throws -> XPTVJSRuntime {
        if let existing = runtimes[site.id] {
            return existing
        }
        let source = try await fetchScript(urlString: site.ext)
        let runtime = try XPTVJSRuntime(scriptSource: source)
        runtimes[site.id] = runtime
        return runtime
    }

    private func fetchScript(urlString: String) async throws -> String {
        if let cached = scriptCache[urlString] {
            return cached
        }
        if urlString.hasPrefix("bundle://") {
            let file = String(urlString.dropFirst("bundle://".count))
            let base = (file as NSString).deletingPathExtension
            let ext = (file as NSString).pathExtension
            guard let bundleURL = Bundle.main.url(forResource: base, withExtension: ext.isEmpty ? "js" : ext),
                  let source = try? String(contentsOf: bundleURL, encoding: .utf8) else {
                throw XPTVRuntimeError.scriptLoadFailed("找不到内置脚本: \(file)")
            }
            scriptCache[urlString] = source
            return source
        }
        guard let url = URL(string: urlString) else {
            throw XPTVRuntimeError.scriptLoadFailed("无效的脚本地址: \(urlString)")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw XPTVRuntimeError.scriptLoadFailed("HTTP \(http.statusCode)")
        }
        var source = String(decoding: data, as: UTF8.self)
        source = patchScriptIfNeeded(source, urlString: urlString)
        scriptCache[urlString] = source
        return source
    }

    private func patchScriptIfNeeded(_ source: String, urlString: String) -> String {
        var patched = source
        // Fix 金牌影院 (jpyy.js): m.jiabaide.cn has an invalid SSL certificate; use www.jiabaide.cn (/detail/ + anonymous detail API fallback)
        let brokenMobileDetail = "let url = appConfig.site.replace('www', 'm') + '/detail/' + id"
        if (urlString.contains("jpyy.js") || patched.contains("jiabaide.cn")) && patched.contains(brokenMobileDetail) {
            let safeDetailPatch = """
            let data = '';
            try {
                const desktopResp = await $fetch.get(appConfig.site + '/detail/' + id, { headers: { 'User-Agent': UA } });
                data = desktopResp.data || '';
            } catch (_) {}
            if (!/episodeList.*?\\[.*?\\}\\]\\}/.test(data)) {
                try {
                    const apiUrl = `${appConfig.site}/api/mw-movie/anonymous/video/detail?id=${id}`;
                    const apiResp = await $fetch.get(apiUrl, { headers: getHeader(apiUrl) });
                    const raw = apiResp.data || '';
                    const parsedApi = JSON.parse(raw);
                    const epList = parsedApi?.data?.episodeList || parsedApi?.data?.vodPlayList?.[0]?.urls;
                    if (Array.isArray(epList) && epList.length > 0) {
                        epList.forEach((e) => {
                            tracks.push({ name: e.name || String(e.nid || ''), ext: { id: id, nid: e.nid || e.url } });
                        });
                        return JSON.stringify({ list: [{ title: '默认分组', tracks }] });
                    }
                } catch (_) {}
            }
            if (!/episodeList.*?\\[.*?\\}\\]\\}/.test(data)) {
                const mobileResp = await $fetch.get(appConfig.site.replace('www', 'm') + '/detail/' + id, { headers: { 'User-Agent': UA } });
                data = mobileResp.data || '';
            }
            """
            patched = patched.replacingOccurrences(
                of: """
                let url = appConfig.site.replace('www', 'm') + '/detail/' + id

                    const { data } = await $fetch.get(url, { headers: { 'User-Agent': UA } })
                """,
                with: safeDetailPatch
            )
            // Fallback in case whitespace differs slightly
            if patched.contains(brokenMobileDetail) {
                patched = patched.replacingOccurrences(of: brokenMobileDetail, with: "let url = appConfig.site + '/detail/' + id")
            }
        }
        return patched
    }
}
