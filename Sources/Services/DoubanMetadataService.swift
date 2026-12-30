import Foundation

struct VodDetailMetadata: Sendable, Hashable {
    let directors: [String]
    let writers: [String]
    let actors: [String]
    let genres: [String]
    let countries: [String]
    let rating: String?
    let year: String?
    let intro: String?
    let backdropURL: String?
}

actor DoubanMetadataService {
    static let shared = DoubanMetadataService()

    private var detailCache: [String: VodDetailMetadata] = [:]
    private var personWorksCache: [String: [String]] = [:]

    private let ua = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36"

    func fetchDetailMetadata(title: String) async -> VodDetailMetadata? {
        let cleanTitle = Self.normalizeTitle(title)
        guard !cleanTitle.isEmpty else { return nil }
        if let cached = detailCache[cleanTitle] {
            return cached
        }

        guard let match = await findBestSubject(query: cleanTitle) else {
            return nil
        }

        let endpointType = match.targetType == "tv" ? "tv" : "movie"
        guard let url = URL(string: "https://m.douban.com/rexxar/api/v2/\(endpointType)/\(match.id)") else {
            return nil
        }

        do {
            let data = try await get(url: url, referer: "https://m.douban.com/")
            let detail = try JSONDecoder().decode(RexxarDetailResponse.self, from: data)
            let meta = VodDetailMetadata(
                directors: (detail.directors ?? []).map(\.name),
                writers: (detail.writers ?? []).map(\.name),
                actors: Array((detail.actors ?? []).map(\.name).prefix(12)),
                genres: detail.genres ?? [],
                countries: detail.countries ?? [],
                rating: detail.rating?.value.map { $0 > 0 ? String(format: "%.1f", $0) : "" }.flatMap { $0.isEmpty ? nil : $0 },
                year: detail.year,
                intro: detail.intro?.trimmingCharacters(in: .whitespacesAndNewlines),
                backdropURL: detail.pic?.large ?? detail.coverUrl
            )
            detailCache[cleanTitle] = meta
            return meta
        } catch {
            // Fallback to subject_abstract if rexxar detail fails
            if let fallback = await fetchSubjectAbstract(id: match.id) {
                detailCache[cleanTitle] = fallback
                return fallback
            }
            return nil
        }
    }

    /// Searches Douban for movie/TV titles associated with an actor, director, or writer query.
    func fetchWorksForPersonOrQuery(_ query: String) async -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if let cached = personWorksCache[trimmed] {
            return cached
        }

        guard let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://m.douban.com/rexxar/api/v2/search?q=\(encoded)&type=movie") else {
            return []
        }

        do {
            let data = try await get(url: url, referer: "https://m.douban.com/")
            let resp = try JSONDecoder().decode(RexxarSearchResponse.self, from: data)
            let items = resp.subjects?.items ?? []

            let hasPerson = items.contains { $0.targetType == "person" }
            var titles: [String] = []
            var seen = Set<String>()

            for item in items {
                guard item.targetType == "movie" || item.targetType == "tv",
                      let t = item.target,
                      let title = t.title?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !title.isEmpty else {
                    continue
                }
                let subtitle = t.cardSubtitle ?? ""
                // Include if a person matched OR subtitle mentions the query (actor/director credit)
                if hasPerson || subtitle.localizedCaseInsensitiveContains(trimmed) {
                    if !seen.contains(title) {
                        seen.insert(title)
                        titles.append(title)
                    }
                }
            }
            let result = Array(titles.prefix(8))
            personWorksCache[trimmed] = result
            return result
        } catch {
            return []
        }
    }

    // MARK: - Private Helpers

    private func findBestSubject(query: String) async -> (id: String, targetType: String)? {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://m.douban.com/rexxar/api/v2/search?q=\(encoded)&type=movie") else {
            return nil
        }
        guard let data = try? await get(url: url, referer: "https://m.douban.com/"),
              let resp = try? JSONDecoder().decode(RexxarSearchResponse.self, from: data) else {
            return nil
        }
        let items = (resp.subjects?.items ?? []).filter {
            $0.targetType == "movie" || $0.targetType == "tv"
        }
        if let exact = items.first(where: { Self.normalizeTitle($0.target?.title ?? "") == query }),
           let id = exact.target?.id {
            return (id, exact.targetType ?? "movie")
        }
        if let first = items.first, let id = first.target?.id {
            return (id, first.targetType ?? "movie")
        }
        return nil
    }

    private func fetchSubjectAbstract(id: String) async -> VodDetailMetadata? {
        guard let url = URL(string: "https://movie.douban.com/j/subject_abstract?subject_id=\(id)") else {
            return nil
        }
        guard let data = try? await get(url: url, referer: "https://movie.douban.com/"),
              let resp = try? JSONDecoder().decode(SubjectAbstractResponse.self, from: data),
              let s = resp.subject else {
            return nil
        }
        return VodDetailMetadata(
            directors: s.directors ?? [],
            writers: [],
            actors: Array((s.actors ?? []).prefix(12)),
            genres: s.types ?? [],
            countries: s.region.map { [$0] } ?? [],
            rating: (s.rate?.isEmpty == false) ? s.rate : nil,
            year: s.releaseYear,
            intro: nil,
            backdropURL: nil
        )
    }

    private func get(url: URL, referer: String) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue(ua, forHTTPHeaderField: "User-Agent")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return data
    }

    private static func normalizeTitle(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = s.range(of: #"\s*[\(（][^\)）]*[\)）]\s*$"#, options: .regularExpression) {
            s.removeSubrange(range)
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Douban JSON Models

private struct RexxarSearchResponse: Decodable {
    let subjects: RexxarSubjectsContainer?
}

private struct RexxarSubjectsContainer: Decodable {
    let items: [RexxarSearchItem]?
}

private struct RexxarSearchItem: Decodable {
    let targetType: String?
    let target: RexxarSearchTarget?

    enum CodingKeys: String, CodingKey {
        case targetType = "target_type"
        case target
    }
}

private struct RexxarSearchTarget: Decodable {
    let id: String?
    let title: String?
    let cardSubtitle: String?

    enum CodingKeys: String, CodingKey {
        case id, title
        case cardSubtitle = "card_subtitle"
    }
}

private struct RexxarDetailResponse: Decodable {
    struct Person: Decodable {
        let name: String
    }
    struct Rating: Decodable {
        let value: Double?
    }
    struct Pic: Decodable {
        let large: String?
    }

    let directors: [Person]?
    let writers: [Person]?
    let actors: [Person]?
    let genres: [String]?
    let countries: [String]?
    let rating: Rating?
    let year: String?
    let intro: String?
    let coverUrl: String?
    let pic: Pic?

    enum CodingKeys: String, CodingKey {
        case directors, writers, actors, genres, countries, rating, year, intro, pic
        case coverUrl = "cover_url"
    }
}

private struct SubjectAbstractResponse: Decodable {
    struct Subject: Decodable {
        let directors: [String]?
        let actors: [String]?
        let types: [String]?
        let region: String?
        let releaseYear: String?
        let rate: String?

        enum CodingKeys: String, CodingKey {
            case directors, actors, types, region, rate
            case releaseYear = "release_year"
        }
    }
    let subject: Subject?
}
