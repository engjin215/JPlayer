import SwiftUI

private enum DiscoverSortOption: String, CaseIterable, Identifiable {
    case hottest = "近期热门"
    case newest = "最新上线"
    case topRated = "评分最高"

    var id: String { rawValue }

    var queryParam: String {
        switch self {
        case .hottest: return "U"
        case .newest: return "R"
        case .topRated: return "S"
        }
    }
}

private struct DiscoverSubject: Decodable, Identifiable, Hashable {
    let id: String
    let title: String
    let rate: String?
    let cover: String?
}

private struct DiscoverResponse: Decodable {
    let data: [DiscoverSubject]?
}

private struct DiscoverFallbackResponse: Decodable {
    let subjects: [DiscoverSubject]?
}

private enum DiscoverHubTab: String, CaseIterable, Identifiable {
    case rankings = "排行榜"
    case filter = "多维找剧"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .rankings: return "flame.fill"
        case .filter: return "slider.horizontal.3"
        }
    }
}

struct DiscoverHubView: View {
    let onSelectTitle: (String) -> Void

    @State private var selectedTab: DiscoverHubTab = .rankings

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ForEach(DiscoverHubTab.allCases) { tab in
                    let isSelected = (selectedTab == tab)
                    Button {
                        selectedTab = tab
                    } label: {
                        Label(tab.rawValue, systemImage: tab.icon)
                            .font(.subheadline.weight(isSelected ? .bold : .medium))
                            .foregroundStyle(isSelected ? .yellow : .white.opacity(0.85))
                            #if !os(tvOS)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(
                                isSelected ? Color.yellow.opacity(0.14) : Color.white.opacity(0.08),
                                in: Capsule()
                            )
                            #endif
                            .overlay {
                                if isSelected {
                                    Capsule().stroke(.yellow, lineWidth: 1.5)
                                }
                            }
                    }
                    #if os(tvOS)
                    .buttonStyle(.bordered)
                    #else
                    .buttonStyle(.plain)
                    #endif
                }
                Spacer()
            }
            #if os(tvOS)
            .padding(.horizontal, 48)
            .padding(.vertical, 14)
            .focusSection()
            #else
            .padding(.horizontal)
            .padding(.vertical, 10)
            #endif

            Divider()
                .overlay(.white.opacity(0.15))

            switch selectedTab {
            case .rankings:
                RankingsView(onSelectTitle: onSelectTitle)
            case .filter:
                DiscoverFilterView(onSelectTitle: onSelectTitle)
            }
        }
        .background(Color(red: 0.06, green: 0.06, blue: 0.08).ignoresSafeArea())
        .navigationTitle("发现")
        .preferredColorScheme(.dark)
    }
}

struct DiscoverFilterView: View {
    let onSelectTitle: (String) -> Void

    @State private var selectedType = "全部"
    @State private var selectedRegion = "全部"
    @State private var selectedGenre = "全部"
    @State private var selectedYear = "全部"
    @State private var selectedSort: DiscoverSortOption = .hottest

    @State private var subjects: [DiscoverSubject] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    private let typeOptions = ["全部", "电影", "电视剧", "动漫", "综艺", "纪录片"]
    private let regionOptions = ["全部", "中国大陆", "中国香港", "中国台湾", "美国", "韩国", "日本", "泰国", "英国"]
    private let genreOptions = ["全部", "动作", "喜剧", "爱情", "科幻", "悬疑", "犯罪", "古装", "恐怖", "奇幻", "战争", "治愈"]
    private let yearOptions = ["全部", "2026", "2025", "2024", "2023", "2022", "2021", "2020"]

    private var filterKey: String {
        "\(selectedType)|\(selectedRegion)|\(selectedGenre)|\(selectedYear)|\(selectedSort.rawValue)"
    }

    var body: some View {
        ZStack {
            Color(red: 0.06, green: 0.06, blue: 0.08).ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    filterMatrix

                    Divider()
                        .overlay(.white.opacity(0.15))

                    if isLoading && subjects.isEmpty {
                        ProgressView("正在筛选片单...")
                            .tint(.white)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 220)
                    } else if let errorMessage, subjects.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "wifi.exclamationmark")
                                .font(.largeTitle)
                                .foregroundStyle(.secondary)
                            Text(errorMessage)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Button("重试") {
                                Task { await loadSubjects() }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity, minHeight: 220)
                    } else if subjects.isEmpty {
                        ContentUnavailableView("暂无匹配影片", systemImage: "film.stack")
                            .frame(maxWidth: .infinity, minHeight: 220)
                    } else {
                        LazyVGrid(columns: VodPosterCardView.gridColumns, spacing: 18) {
                            ForEach(subjects) { item in
                                Button {
                                    onSelectTitle(item.title)
                                } label: {
                                    VodPosterCardView(
                                        title: item.title,
                                        imageURL: item.cover ?? "",
                                        bottomRightBadge: (item.rate?.isEmpty == false) ? item.rate : nil,
                                        bottomRightIcon: "star.fill",
                                        bottomRightTextColor: .yellow,
                                        subtitle: selectedYear == "全部" ? nil : "\(selectedYear) 年"
                                    )
                                }
                                #if os(tvOS)
                                .buttonStyle(.card)
                                #else
                                .buttonStyle(.plain)
                                #endif
                            }
                        }
                        #if os(tvOS)
                        .focusSection()
                        #endif
                    }
                }
                #if os(tvOS)
                .padding(.horizontal, 48)
                .padding(.vertical, 28)
                #else
                .padding()
                #endif
            }
        }
        .navigationTitle("找剧")
        .preferredColorScheme(.dark)
        .task(id: filterKey) {
            await loadSubjects()
        }
    }

    private var filterMatrix: some View {
        VStack(alignment: .leading, spacing: 10) {
            filterRow(title: "类型", options: typeOptions, selection: $selectedType)
            filterRow(title: "地区", options: regionOptions, selection: $selectedRegion)
            filterRow(title: "题材", options: genreOptions, selection: $selectedGenre)
            filterRow(title: "年份", options: yearOptions, selection: $selectedYear)
            sortRow
        }
    }

    private func filterRow(title: String, options: [String], selection: Binding<String>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.65))
                #if os(tvOS)
                .frame(width: 96, alignment: .leading)
                #else
                .frame(width: 56, alignment: .leading)
                #endif

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(options, id: \.self) { opt in
                        let isSelected = (selection.wrappedValue == opt)
                        Button {
                            selection.wrappedValue = opt
                        } label: {
                            Text(opt)
                                .font(.subheadline.weight(isSelected ? .bold : .regular))
                                .foregroundStyle(isSelected ? .yellow : .white.opacity(0.85))
                                #if !os(tvOS)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    isSelected ? Color.yellow.opacity(0.14) : Color.white.opacity(0.08),
                                    in: Capsule()
                                )
                                #endif
                                .overlay {
                                    if isSelected {
                                        Capsule().stroke(.yellow, lineWidth: 1.5)
                                    }
                                }
                        }
                        #if os(tvOS)
                        .buttonStyle(.bordered)
                        #else
                        .buttonStyle(.plain)
                        #endif
                    }
                }
                .padding(.vertical, 2)
            }
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }

    private var sortRow: some View {
        HStack(alignment: .center, spacing: 12) {
            Text("排序")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.65))
                #if os(tvOS)
                .frame(width: 96, alignment: .leading)
                #else
                .frame(width: 56, alignment: .leading)
                #endif

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(DiscoverSortOption.allCases) { opt in
                        let isSelected = (selectedSort == opt)
                        Button {
                            selectedSort = opt
                        } label: {
                            Text(opt.rawValue)
                                .font(.subheadline.weight(isSelected ? .bold : .regular))
                                .foregroundStyle(isSelected ? .yellow : .white.opacity(0.85))
                                #if !os(tvOS)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    isSelected ? Color.yellow.opacity(0.14) : Color.white.opacity(0.08),
                                    in: Capsule()
                                )
                                #endif
                                .overlay {
                                    if isSelected {
                                        Capsule().stroke(.yellow, lineWidth: 1.5)
                                    }
                                }
                        }
                        #if os(tvOS)
                        .buttonStyle(.bordered)
                        #else
                        .buttonStyle(.plain)
                        #endif
                    }
                }
                .padding(.vertical, 2)
            }
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }

    private func loadSubjects() async {
        isLoading = true
        errorMessage = nil

        var tags: [String] = []
        if selectedType != "全部" { tags.append(selectedType) }
        if selectedRegion != "全部" { tags.append(selectedRegion) }
        if selectedGenre != "全部" { tags.append(selectedGenre) }
        if tags.isEmpty { tags = ["电影"] }

        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "sort", value: selectedSort.queryParam),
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

        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            if let decoded = try? JSONDecoder().decode(DiscoverResponse.self, from: data),
               let items = decoded.data, !items.isEmpty {
                subjects = items
                isLoading = false
                return
            }
        } catch {
            // Fall through to fallback endpoint
        }

        // Fallback to search_subjects when new_search_subjects is rate-limited or returns empty/unexpected shape
        let fallbackType = (selectedType == "电影" || selectedType == "全部") ? "movie" : "tv"
        let fallbackTag: String
        if selectedRegion != "全部" && fallbackType == "tv" {
            switch selectedRegion {
            case "中国大陆": fallbackTag = "国产剧"
            case "美国": fallbackTag = "美剧"
            case "韩国": fallbackTag = "韩剧"
            case "日本": fallbackTag = (selectedType == "动漫") ? "日本动画" : "日剧"
            default: fallbackTag = "热门"
            }
        } else if selectedType == "综艺" {
            fallbackTag = "综艺"
        } else if selectedType == "动漫" {
            fallbackTag = "日本动画"
        } else if selectedSort == .topRated {
            fallbackTag = "豆瓣高分"
        } else if selectedSort == .newest {
            fallbackTag = "最新"
        } else {
            fallbackTag = "热门"
        }

        let fallbackSort: String
        switch selectedSort {
        case .hottest: fallbackSort = "recommend"
        case .newest: fallbackSort = "time"
        case .topRated: fallbackSort = "rank"
        }

        var fbComponents = URLComponents(string: "https://movie.douban.com/j/search_subjects")!
        fbComponents.queryItems = [
            URLQueryItem(name: "type", value: fallbackType),
            URLQueryItem(name: "tag", value: fallbackTag),
            URLQueryItem(name: "sort", value: fallbackSort),
            URLQueryItem(name: "page_limit", value: "36"),
            URLQueryItem(name: "page_start", value: "0")
        ]
        var fbRequest = URLRequest(url: fbComponents.url!)
        fbRequest.timeoutInterval = 15
        fbRequest.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36",
            forHTTPHeaderField: "User-Agent"
        )
        fbRequest.setValue("https://movie.douban.com/", forHTTPHeaderField: "Referer")

        do {
            let (fbData, _) = try await URLSession.shared.data(for: fbRequest)
            if let fbDecoded = try? JSONDecoder().decode(DiscoverFallbackResponse.self, from: fbData),
               let items = fbDecoded.subjects, !items.isEmpty {
                subjects = items
                isLoading = false
                return
            }
            errorMessage = "当前筛选条件暂未返回数据，请稍后重试或切换条件。"
        } catch {
            errorMessage = "豆瓣片库暂时无法连接，请稍后重试。"
        }
        isLoading = false
    }
}
