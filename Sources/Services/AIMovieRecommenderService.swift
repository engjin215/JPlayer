import Foundation

struct AIRecommendationItem: Identifiable, Hashable {
    var id: String { "\(title)|\(year ?? "")" }
    let title: String
    let rating: String
    let reason: String
    let coverURL: String?
    let year: String?
}

struct AIRecommendationResult {
    let summary: String
    let items: [AIRecommendationItem]
}

actor AIMovieRecommenderService {
    static let shared = AIMovieRecommenderService()

    func recommend(prompt rawPrompt: String) async -> AIRecommendationResult {
        let prompt = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else {
            return AIRecommendationResult(summary: "请输入你想看的影片类型或需求", items: [])
        }

        // Optional: if user configured a custom Gemini/OpenAI-compatible API key, try it first
        if let customKey = UserDefaults.standard.string(forKey: "xptv_ai_api_key")?.trimmingCharacters(in: .whitespacesAndNewlines),
           !customKey.isEmpty {
            if let llmResult = await recommendViaLLM(prompt: prompt, apiKey: customKey),
               !llmResult.items.isEmpty {
                return llmResult
            }
        }

        return await recommendViaSmartCatalog(prompt: prompt)
    }

    // MARK: - Built-in Zero-Config Smart Recommender (Douban Real-time Catalog)

    private func recommendViaSmartCatalog(prompt: String) async -> AIRecommendationResult {
        let parsed = parseIntent(prompt)
        var items = await queryDoubanCatalog(tags: parsed.tags, sort: parsed.sort)

        if items.isEmpty && parsed.tags.count > 1 {
            items = await queryDoubanCatalog(tags: [parsed.tags[0]], sort: parsed.sort)
        }

        if items.isEmpty {
            let related = await DoubanMetadataService.shared.fetchWorksForPersonOrQuery(prompt)
            items = related.map {
                AIRecommendationItem(
                    title: $0,
                    rating: "",
                    reason: "相关高匹配推荐",
                    coverURL: nil,
                    year: nil
                )
            }
        }

        let tagLabel = parsed.tags.joined(separator: " · ")
        let summary = items.isEmpty
            ? "未找到匹配的推荐片单，请尝试换个描述"
            : "AI 为你挑选「\(tagLabel)」推荐片单（点击影片直接全网搜源）"
        return AIRecommendationResult(summary: summary, items: Array(items.prefix(12)))
    }

    private func parseIntent(_ prompt: String) -> (tags: [String], sort: String) {
        let lower = prompt.lowercased()
        var tags: [String] = []

        // 1. Media type
        if lower.contains("动漫") || lower.contains("动画") || lower.contains("番剧") || lower.contains("新番") {
            tags.append("动漫")
        } else if lower.contains("综艺") || lower.contains("真人秀") || lower.contains("脱口秀") {
            tags.append("综艺")
        } else if lower.contains("纪录片") || lower.contains("记录片") {
            tags.append("纪录片")
        } else if lower.contains("剧") || lower.contains("连续剧") || lower.contains("美剧") || lower.contains("韩剧") || lower.contains("日剧") || lower.contains("港剧") || lower.contains("台剧") || lower.contains("国产剧") || lower.contains("短剧") {
            tags.append("电视剧")
        } else {
            tags.append("电影")
        }

        // 2. Region
        if lower.contains("国产") || lower.contains("内地") || lower.contains("大陆") || lower.contains("华语") || lower.contains("中国") {
            tags.append("中国大陆")
        } else if lower.contains("香港") || lower.contains("港片") || lower.contains("港剧") || lower.contains("tvb") {
            tags.append("中国香港")
        } else if lower.contains("台湾") || lower.contains("台剧") {
            tags.append("中国台湾")
        } else if lower.contains("美国") || lower.contains("美剧") || lower.contains("好莱坞") || lower.contains("欧美") {
            tags.append("美国")
        } else if lower.contains("韩国") || lower.contains("韩剧") || lower.contains("韩影") {
            tags.append("韩国")
        } else if lower.contains("日本") || lower.contains("日剧") || lower.contains("日漫") {
            tags.append("日本")
        } else if lower.contains("泰国") || lower.contains("泰剧") {
            tags.append("泰国")
        } else if lower.contains("英国") || lower.contains("英剧") {
            tags.append("英国")
        }

        // 3. Genre / Mood
        let genreMap: [(String, String)] = [
            ("喜剧", "喜剧"), ("搞笑", "喜剧"), ("下饭", "喜剧"), ("轻松", "喜剧"),
            ("悬疑", "悬疑"), ("烧脑", "悬疑"), ("推理", "悬疑"),
            ("犯罪", "犯罪"), ("警匪", "犯罪"), ("黑帮", "犯罪"),
            ("科幻", "科幻"), ("太空", "科幻"), ("末日", "科幻"),
            ("动作", "动作"), ("武打", "动作"), ("枪战", "动作"),
            ("爱情", "爱情"), ("甜宠", "爱情"), ("浪漫", "爱情"),
            ("古装", "古装"), ("仙侠", "古装"), ("武侠", "武侠"),
            ("恐怖", "恐怖"), ("惊悚", "惊悚"), ("鬼片", "恐怖"),
            ("家庭", "家庭"), ("温情", "家庭"), ("治愈", "治愈"),
            ("战争", "战争"), ("历史", "历史"), ("奇幻", "奇幻")
        ]
        for (kw, tag) in genreMap where lower.contains(kw) {
            if !tags.contains(tag) {
                tags.append(tag)
            }
            break
        }

        // 4. Sort preference: U = 近期热门, S = 评分最高, R = 最新上映
        let sort: String
        if lower.contains("高分") || lower.contains("经典") || lower.contains("口碑") || lower.contains("必看") {
            sort = "S"
        } else if lower.contains("最新") || lower.contains("新出") || lower.contains("今年") || lower.contains("2026") || lower.contains("2025") {
            sort = "R"
        } else {
            sort = "U"
        }

        return (tags, sort)
    }

    private func queryDoubanCatalog(tags: [String], sort: String) async -> [AIRecommendationItem] {
        var components = URLComponents(string: "https://movie.douban.com/j/new_search_subjects")!
        components.queryItems = [
            URLQueryItem(name: "sort", value: sort),
            URLQueryItem(name: "range", value: "0,10"),
            URLQueryItem(name: "tags", value: tags.joined(separator: ",")),
            URLQueryItem(name: "start", value: "0")
        ]
        guard let url = components.url else { return [] }

        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36", forHTTPHeaderField: "User-Agent")
        request.setValue("https://movie.douban.com/", forHTTPHeaderField: "Referer")

        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rows = json["data"] as? [[String: Any]] else {
                return []
            }
            return rows.compactMap { row in
                guard let title = row["title"] as? String, !title.isEmpty else { return nil }
                let rate = (row["rate"] as? String) ?? ""
                let cover = row["cover"] as? String
                let directors = (row["directors"] as? [String]) ?? []
                let casts = (row["casts"] as? [String]) ?? []
                var reasonParts: [String] = []
                if let d = directors.first, !d.isEmpty { reasonParts.append("导演: \(d)") }
                if !casts.isEmpty { reasonParts.append("主演: \(casts.prefix(2).joined(separator: "/"))") }
                let reason = reasonParts.isEmpty ? tags.joined(separator: " · ") : reasonParts.joined(separator: " · ")
                return AIRecommendationItem(
                    title: title,
                    rating: rate,
                    reason: reason,
                    coverURL: cover,
                    year: nil
                )
            }
        } catch {
            return []
        }
    }

    // MARK: - Optional LLM Support (OpenAI-Compatible / Gemini)

    private func recommendViaLLM(prompt: String, apiKey: String) async -> AIRecommendationResult? {
        let baseURL = UserDefaults.standard.string(forKey: "xptv_ai_base_url")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpoint = (baseURL?.isEmpty == false ? baseURL! : "https://api.openai.com/v1")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/chat/completions"
        let model = UserDefaults.standard.string(forKey: "xptv_ai_model")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelName = (model?.isEmpty == false ? model! : "gpt-4o-mini")

        guard let url = URL(string: endpoint) else { return nil }
        let systemPrompt = """
        你是一个专业影视推荐助手。根据用户的描述推荐 8 部最匹配的真实电影/剧集/动漫/综艺。
        只返回合法 JSON，不要包含 Markdown 代码块，格式：
        {"summary":"一句话说明推荐思路","items":[{"title":"片名","year":"年份","rating":"豆瓣评分","reason":"15字内推荐理由"}]}
        """
        let payload: [String: Any] = [
            "model": modelName,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": prompt]
            ],
            "temperature": 0.4
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return nil }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = body

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = root["choices"] as? [[String: Any]],
                  let message = choices.first?["message"] as? [String: Any],
                  let content = message["content"] as? String else {
                return nil
            }
            let cleaned = content
                .replacingOccurrences(of: "```json", with: "")
                .replacingOccurrences(of: "```", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let jsonData = cleaned.data(using: .utf8),
                  let parsed = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
                  let rawItems = parsed["items"] as? [[String: Any]] else {
                return nil
            }
            let summary = (parsed["summary"] as? String) ?? "AI 推荐片单"
            let items = rawItems.compactMap { row -> AIRecommendationItem? in
                guard let title = row["title"] as? String, !title.isEmpty else { return nil }
                return AIRecommendationItem(
                    title: title,
                    rating: (row["rating"] as? String) ?? "",
                    reason: (row["reason"] as? String) ?? "AI 精选推荐",
                    coverURL: nil,
                    year: row["year"] as? String
                )
            }
            return AIRecommendationResult(summary: summary, items: items)
        } catch {
            return nil
        }
    }
}
