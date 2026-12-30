import SwiftUI

struct RankingBoard: Identifiable, Hashable {
    let id: String
    let name: String
    let type: String
    let tag: String
    let sort: String

    static let defaults: [RankingBoard] = [
        RankingBoard(id: "movie_hot", name: "热门电影", type: "movie", tag: "热门", sort: "recommend"),
        RankingBoard(id: "movie_new", name: "最新电影", type: "movie", tag: "最新", sort: "time"),
        RankingBoard(id: "movie_top", name: "高分电影", type: "movie", tag: "豆瓣高分", sort: "rank"),
        RankingBoard(id: "tv_hot", name: "热门剧集", type: "tv", tag: "热门", sort: "recommend"),
        RankingBoard(id: "tv_cn", name: "国产剧", type: "tv", tag: "国产剧", sort: "recommend"),
        RankingBoard(id: "tv_us", name: "美剧", type: "tv", tag: "美剧", sort: "recommend"),
        RankingBoard(id: "tv_kr", name: "韩剧", type: "tv", tag: "韩剧", sort: "recommend"),
        RankingBoard(id: "tv_jp", name: "日剧", type: "tv", tag: "日剧", sort: "recommend"),
        RankingBoard(id: "tv_anime", name: "动漫", type: "tv", tag: "日本动画", sort: "recommend"),
        RankingBoard(id: "tv_show", name: "综艺", type: "tv", tag: "综艺", sort: "recommend")
    ]
}

struct RankingSubject: Decodable, Identifiable, Hashable {
    let id: String
    let title: String
    let rate: String
    let cover: String
    let episodesInfo: String?

    enum CodingKeys: String, CodingKey {
        case id, title, rate, cover
        case episodesInfo = "episodes_info"
    }
}

private struct DoubanSearchSubjectsResponse: Decodable {
    let subjects: [RankingSubject]
}

private struct DoubanNewSearchSubjectsResponse: Decodable {
    struct Item: Decodable {
        let id: String
        let title: String
        let rate: String
        let cover: String
    }
    let data: [Item]
}

enum RankingSortOption: String, CaseIterable, Identifiable {
    case defaultSort = "默认"
    case newest = "最新上线"
    case hottest = "近期热门"
    case topRated = "评分最高"

    var id: String { rawValue }
}

struct RankingsView: View {
    let onSelectTitle: (String) -> Void

    @State private var selectedBoard = RankingBoard.defaults[0]
    @State private var selectedYear = "全部"
    @State private var selectedRegion = "全部"
    @State private var selectedSort: RankingSortOption = .defaultSort
    @State private var subjects: [RankingSubject] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    private let yearOptions = ["全部", "2026", "2025", "2024", "2023", "2022", "2021", "2020"]
    private let regionOptions = ["全部", "中国大陆", "中国香港", "中国台湾", "美国", "韩国", "日本", "泰国", "英国"]
    private let columns = VodPosterCardView.gridColumns

    var body: some View {
        VStack(spacing: 0) {
            boardPickerBar

            Divider()

            if isLoading && subjects.isEmpty {
                ProgressView("正在加载排行榜...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage, subjects.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("重试") {
                        Task { await loadBoard(selectedBoard) }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(Array(subjects.enumerated()), id: \.element.id) { index, item in
                            Button {
                                onSelectTitle(item.title)
                            } label: {
                                RankingCardCell(rank: index + 1, item: item)
                            }
                            #if os(tvOS)
                            .buttonStyle(.card)
                            #else
                            .buttonStyle(.plain)
                            #endif
                        }
                    }
                    .padding()
                }
            }
        }
        .navigationTitle("影视排行榜")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await loadBoard(selectedBoard) }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
            }
        }
        .task(id: "\(selectedBoard.id)|\(selectedYear)|\(selectedRegion)|\(selectedSort.rawValue)") {
            await loadBoard(selectedBoard)
        }
    }

    private var boardPickerBar: some View {
        VStack(spacing: 6) {
            #if os(tvOS)
            HStack(spacing: 16) {
                Menu {
                    ForEach(RankingBoard.defaults) { board in
                        Button {
                            selectedBoard = board
                        } label: {
                            if selectedBoard.id == board.id {
                                Label(board.name, systemImage: "checkmark")
                            } else {
                                Text(board.name)
                            }
                        }
                    }
                } label: {
                    Label("榜单：\(selectedBoard.name)", systemImage: "line.3.horizontal.decrease.circle")
                }
                .buttonStyle(.borderedProminent)

                yearAndSortMenus

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(RankingBoard.defaults) { board in
                            let isSelected = selectedBoard.id == board.id
                            Button {
                                selectedBoard = board
                            } label: {
                                Text(board.name)
                                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            }
                            .buttonStyle(.bordered)
                            .tint(isSelected ? .accentColor : nil)
                        }
                    }
                    .padding(.vertical, 8)
                }
                .focusSection()
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 8)
            .focusSection()
            #else
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(RankingBoard.defaults) { board in
                        let isSelected = selectedBoard.id == board.id
                        Button {
                            selectedBoard = board
                        } label: {
                            Text(board.name)
                                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary),
                                    in: Capsule()
                                )
                                .foregroundStyle(isSelected ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
                .padding(.top, 8)
            }

            HStack(spacing: 10) {
                yearAndSortMenus
                Spacer()
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
            #endif
        }
        .background(.regularMaterial)
    }

    private var yearAndSortMenus: some View {
        Group {
            Menu {
                ForEach(yearOptions, id: \.self) { yr in
                    Button {
                        selectedYear = yr
                    } label: {
                        if selectedYear == yr {
                            Label(yr == "全部" ? "全部年份" : "\(yr) 年", systemImage: "checkmark")
                        } else {
                            Text(yr == "全部" ? "全部年份" : "\(yr) 年")
                        }
                    }
                }
            } label: {
                Label("年份：\(selectedYear)", systemImage: "calendar")
                    #if !os(tvOS)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.quaternary, in: Capsule())
                    #endif
            }
            #if os(tvOS)
            .buttonStyle(.bordered)
            #endif

            Menu {
                ForEach(regionOptions, id: \.self) { region in
                    Button {
                        selectedRegion = region
                    } label: {
                        if selectedRegion == region {
                            Label(region == "全部" ? "全部地区" : region, systemImage: "checkmark")
                        } else {
                            Text(region == "全部" ? "全部地区" : region)
                        }
                    }
                }
            } label: {
                Label("地区：\(selectedRegion)", systemImage: "globe")
                    #if !os(tvOS)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.quaternary, in: Capsule())
                    #endif
            }
            #if os(tvOS)
            .buttonStyle(.bordered)
            #endif

            Menu {
                ForEach(RankingSortOption.allCases) { opt in
                    Button {
                        selectedSort = opt
                    } label: {
                        if selectedSort == opt {
                            Label(opt.rawValue, systemImage: "checkmark")
                        } else {
                            Text(opt.rawValue)
                        }
                    }
                }
            } label: {
                Label("排序：\(selectedSort.rawValue)", systemImage: "arrow.up.arrow.down")
                    #if !os(tvOS)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.quaternary, in: Capsule())
                    #endif
            }
            #if os(tvOS)
            .buttonStyle(.bordered)
            #endif
        }
    }

    private func loadBoard(_ board: RankingBoard) async {
        isLoading = true
        errorMessage = nil
        do {
            if selectedYear == "全部" && selectedRegion == "全部" && selectedSort == .defaultSort {
                var components = URLComponents(string: "https://movie.douban.com/j/search_subjects")!
                components.queryItems = [
                    URLQueryItem(name: "type", value: board.type),
                    URLQueryItem(name: "tag", value: board.tag),
                    URLQueryItem(name: "sort", value: board.sort),
                    URLQueryItem(name: "page_limit", value: "36"),
                    URLQueryItem(name: "page_start", value: "0")
                ]
                var request = URLRequest(url: components.url!)
                request.timeoutInterval = 15
                request.setValue(
                    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36",
                    forHTTPHeaderField: "User-Agent"
                )
                request.setValue("https://movie.douban.com/", forHTTPHeaderField: "Referer")

                let (data, _) = try await URLSession.shared.data(for: request)
                let decoded = try JSONDecoder().decode(DoubanSearchSubjectsResponse.self, from: data)
                subjects = decoded.subjects
            } else {
                var tags: [String] = [board.type == "movie" ? "电影" : "电视剧"]
                if board.tag == "日本动画" { tags = ["动漫"] }
                else if board.tag == "综艺" { tags = ["综艺"] }

                if selectedRegion != "全部" {
                    tags.append(selectedRegion)
                } else {
                    if board.tag == "国产剧" { tags.append("中国大陆") }
                    else if board.tag == "美剧" { tags.append("美国") }
                    else if board.tag == "韩剧" { tags.append("韩国") }
                    else if board.tag == "日剧" { tags.append("日本") }
                    else if board.tag == "日本动画" { tags.append("日本") }
                }

                let sortParam: String
                switch selectedSort {
                case .newest: sortParam = "R"
                case .hottest: sortParam = "U"
                case .topRated: sortParam = "S"
                case .defaultSort:
                    sortParam = (board.sort == "time") ? "R" : (board.sort == "rank" ? "S" : "U")
                }

                var queryItems: [URLQueryItem] = [
                    URLQueryItem(name: "sort", value: sortParam),
                    URLQueryItem(name: "range", value: "0,10"),
                    URLQueryItem(name: "tags", value: tags.joined(separator: ",")),
                    URLQueryItem(name: "start", value: "0")
                ]
                if selectedYear != "全部" {
                    queryItems.append(URLQueryItem(name: "year_range", value: "\(selectedYear),\(selectedYear)"))
                }

                var components = URLComponents(string: "https://movie.douban.com/j/new_search_subjects")!
                components.queryItems = queryItems
                var request = URLRequest(url: components.url!)
                request.timeoutInterval = 15
                request.setValue(
                    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36",
                    forHTTPHeaderField: "User-Agent"
                )
                request.setValue("https://movie.douban.com/", forHTTPHeaderField: "Referer")

                let (data, _) = try await URLSession.shared.data(for: request)
                let decoded = try JSONDecoder().decode(DoubanNewSearchSubjectsResponse.self, from: data)
                subjects = decoded.data.map {
                    RankingSubject(id: $0.id, title: $0.title, rate: $0.rate, cover: $0.cover, episodesInfo: selectedYear == "全部" ? nil : selectedYear)
                }
            }
        } catch {
            errorMessage = "排行榜加载失败：\(error.localizedDescription)"
        }
        isLoading = false
    }
}

private struct RankingCardCell: View {
    let rank: Int
    let item: RankingSubject

    var body: some View {
        VodPosterCardView(
            title: item.title,
            imageURL: item.cover,
            topLeftBadge: "#\(rank)",
            topLeftBadgeColor: rankColor,
            bottomRightBadge: item.rate.isEmpty ? nil : item.rate,
            bottomRightIcon: "star.fill",
            bottomRightTextColor: .yellow,
            subtitle: item.episodesInfo
        )
    }

    private var rankColor: Color {
        switch rank {
        case 1: return .orange
        case 2: return .pink
        case 3: return .purple
        default: return .black.opacity(0.72)
        }
    }
}
