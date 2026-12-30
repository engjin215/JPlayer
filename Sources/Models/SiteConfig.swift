import Foundation

// MARK: - Flexible JSON Value

/// Type-erased JSON value for dynamic `ext` payloads passed between Swift and XPTV JS scripts.
enum JSONValue: Codable, Hashable, Sendable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let bool = try? container.decode(Bool.self) {
            self = .bool(bool)
        } else if let int = try? container.decode(Int.self) {
            self = .int(int)
        } else if let double = try? container.decode(Double.self) {
            self = .double(double)
        } else if let string = try? container.decode(String.self) {
            self = .string(string)
        } else if let array = try? container.decode([JSONValue].self) {
            self = .array(array)
        } else if let object = try? container.decode([String: JSONValue].self) {
            self = .object(object)
        } else {
            throw DecodingError.typeMismatch(
                JSONValue.self,
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Unsupported JSON value")
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    var objectValue: [String: JSONValue] {
        if case .object(let dict) = self { return dict }
        return [:]
    }

    var stringValue: String? {
        switch self {
        case .string(let s): return s
        case .int(let i): return String(i)
        case .double(let d): return String(d)
        case .bool(let b): return String(b)
        default: return nil
        }
    }
}

// MARK: - Sites Configuration

struct SitesDocument: Codable, Sendable {
    var sites: [SiteItem]
}

struct SiteItem: Codable, Identifiable, Hashable, Sendable {
    var id: String { "\(type)|\(api)|\(ext)" }
    let name: String
    let type: Int
    let api: String
    let ext: String

    init(name: String, type: Int, api: String, ext: String = "") {
        self.name = name
        self.type = type
        self.api = api
        self.ext = ext
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? container.decode(String.self, forKey: .name)) ?? "未命名"
        type = (try? container.decode(Int.self, forKey: .type)) ?? 3
        api = (try? container.decode(String.self, forKey: .api)) ?? ""
        ext = (try? container.decode(String.self, forKey: .ext)) ?? ""
    }
}

// MARK: - XPTV Script Models

struct AppConfig: Codable, Sendable {
    let ver: Int?
    let title: String?
    let site: String?
    let tabs: [TabItem]

    init(ver: Int? = nil, title: String? = nil, site: String? = nil, tabs: [TabItem] = []) {
        self.ver = ver
        self.title = title
        self.site = site
        self.tabs = tabs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ver = try? container.decode(Int.self, forKey: .ver)
        title = try? container.decode(String.self, forKey: .title)
        site = try? container.decode(String.self, forKey: .site)
        tabs = (try? container.decode([TabItem].self, forKey: .tabs)) ?? []
    }
}

struct TabItem: Codable, Identifiable, Hashable, Sendable {
    var id: String { "\(name)|\(extHash)" }
    let name: String
    let ext: JSONValue?

    private var extHash: String {
        guard let ext, let data = try? JSONEncoder().encode(ext) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
}

struct CardsResponse: Codable, Sendable {
    let list: [VodCard]
    let filter: [FilterGroup]?

    init(list: [VodCard], filter: [FilterGroup]? = nil) {
        self.list = list
        self.filter = filter
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        list = (try? container.decode([VodCard].self, forKey: .list)) ?? []
        filter = try? container.decode([FilterGroup].self, forKey: .filter)
    }
}

struct VodCard: Codable, Identifiable, Hashable, Sendable {
    var id: String { "\(vodId)|\(vodName)" }
    let vodId: String
    let vodName: String
    let vodPic: String
    let vodRemarks: String
    let vodPubdate: String
    let ext: JSONValue?

    enum CodingKeys: String, CodingKey {
        case vodId = "vod_id"
        case vodName = "vod_name"
        case vodPic = "vod_pic"
        case vodRemarks = "vod_remarks"
        case vodPubdate = "vod_pubdate"
        case ext
    }

    init(
        vodId: String,
        vodName: String,
        vodPic: String,
        vodRemarks: String = "",
        vodPubdate: String = "",
        ext: JSONValue? = nil
    ) {
        self.vodId = vodId
        self.vodName = vodName
        self.vodPic = vodPic
        self.vodRemarks = vodRemarks
        self.vodPubdate = vodPubdate
        self.ext = ext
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
        vodPubdate = (try? container.decode(String.self, forKey: .vodPubdate)) ?? ""
        ext = try? container.decode(JSONValue.self, forKey: .ext)
    }
}

struct FilterGroup: Codable, Identifiable, Hashable, Sendable {
    var id: String { key }
    let name: String
    let key: String
    let initValue: String?
    let value: [FilterOption]

    enum CodingKeys: String, CodingKey {
        case name
        case key
        case initValue = "init"
        case value
    }
}

struct FilterOption: Codable, Identifiable, Hashable, Sendable {
    var id: String { "\(n)|\(v)" }
    let n: String
    let v: String

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        n = (try? container.decode(String.self, forKey: .n)) ?? ""
        if let s = try? container.decode(String.self, forKey: .v) {
            v = s
        } else if let i = try? container.decode(Int.self, forKey: .v) {
            v = String(i)
        } else {
            v = ""
        }
    }
}

struct TracksResponse: Codable, Sendable {
    let list: [TrackGroup]

    init(list: [TrackGroup]) {
        self.list = list
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        list = (try? container.decode([TrackGroup].self, forKey: .list)) ?? []
    }
}

struct TrackGroup: Codable, Identifiable, Hashable, Sendable {
    var id: String { title }
    let title: String
    let tracks: [TrackItem]

    init(title: String, tracks: [TrackItem]) {
        self.title = title
        self.tracks = tracks
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? container.decode(String.self, forKey: .title)) ?? "默认"
        tracks = (try? container.decode([TrackItem].self, forKey: .tracks)) ?? []
    }
}

struct TrackItem: Codable, Identifiable, Hashable, Sendable {
    var id: String { "\(name)|\(extHash)" }
    let name: String
    let pan: String?
    let ext: JSONValue?

    private var extHash: String {
        guard let ext, let data = try? JSONEncoder().encode(ext) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
}

struct PlayInfo: Codable, Hashable, Sendable {
    let urls: [String]
    let headers: [[String: String]]?
    let labels: [String]?

    init(urls: [String], headers: [[String: String]]? = nil, labels: [String]? = nil) {
        self.urls = urls
        self.headers = headers
        self.labels = labels
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        urls = (try? container.decode([String].self, forKey: .urls)) ?? []
        if let arr = try? container.decode([[String: String]].self, forKey: .headers) {
            headers = arr
        } else if let single = try? container.decode([String: String].self, forKey: .headers) {
            headers = [single]
        } else {
            headers = nil
        }
        labels = try? container.decode([String].self, forKey: .labels)
    }

    func headers(for index: Int) -> [String: String] {
        guard let headers, !headers.isEmpty else { return [:] }
        if index < headers.count { return headers[index] }
        return headers[0]
    }

    func label(for index: Int) -> String {
        if let labels, index < labels.count {
            let trimmed = labels[index].trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return "线路 \(index + 1)"
    }
}
