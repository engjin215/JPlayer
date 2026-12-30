import SwiftUI

enum SidebarSelection: Hashable {
    case featured
    case discover
    case globalSearch
    case localMedia
    case history
    case favorites
    case site(SiteItem)
}

#if os(tvOS)
private enum TVTab: Hashable {
    case featured
    case sites
    case discover
    case search
    case localMedia
    case history
    case favorites
    case settings
}
#endif

struct ContentView: View {
    @AppStorage("xptv_appearance_mode_v1") private var appearanceRaw = AppearanceMode.system.rawValue
    @State private var siteStore = SiteStore.shared
    @State private var selection: SidebarSelection?
    #if os(tvOS)
    @State private var tvTab: TVTab = .sites
    #endif
    @State private var pendingGlobalSearchQuery: String?
    @State private var showSiteImport = false
    @State private var isSitesExpanded = true

    @State private var appConfig: AppConfig?
    @State private var selectedTab: TabItem?
    @State private var cards: [VodCard] = []
    @State private var filterGroups: [FilterGroup] = []
    @State private var selectedFilters: [String: String] = [:]
    @State private var localYearFilter = "全部"
    @State private var localRegionFilter = "全部"
    @State private var localNewestFirst = false
    private let quickYearOptions = ["全部", "2026", "2025", "2024", "2023", "2022", "2021", "2020"]
    private let quickRegionOptions = ["全部", "中国大陆", "中国香港", "中国台湾", "美国", "韩国", "日本", "泰国", "英国"]

    @State private var currentPage = 1
    @State private var hasMorePages = true
    @State private var isLoadingConfig = false
    @State private var isLoadingCards = false
    @State private var errorMessage: String?

    @State private var searchText = ""
    @State private var isSearchActive = false

    private let columns = VodPosterCardView.gridColumns

    var body: some View {
        #if os(tvOS)
        tvOSBody
            .onAppear {
                if selection == nil, let first = siteStore.selectedSite ?? siteStore.sites.first {
                    selection = .site(first)
                }
            }
            .task(id: activeSite?.id) {
                await loadSiteConfig()
            }
        #else
        NavigationSplitView {
            sidebar
        } detail: {
            detailContent
        }
        .sheet(isPresented: $showSiteImport) {
            SiteImportView(siteStore: siteStore)
        }
        .onAppear {
            if selection == nil, let first = siteStore.selectedSite ?? siteStore.sites.first {
                selection = .site(first)
            }
        }
        .onChange(of: selection) { _, newValue in
            if case .site(let site) = newValue {
                siteStore.selectedSite = site
            }
        }
        .task(id: activeSite?.id) {
            await loadSiteConfig()
        }
        #endif
    }

    #if os(tvOS)
    private var tvOSBody: some View {
        Group {
            if #available(tvOS 18.0, *) {
                tvOSTabView
                    .tabViewStyle(.sidebarAdaptable)
            } else {
                tvOSTabView
            }
        }
    }

    private var tvOSTabView: some View {
        TabView(selection: $tvTab) {
            NavigationStack {
                FeaturedHomeView(
                    onOpenHistory: { tvTab = .history },
                    onOpenFavorites: { tvTab = .favorites },
                    onOpenDiscover: { tvTab = .discover }
                )
            }
            .tabItem {
                Label("精选", systemImage: "sparkles")
            }
            .tag(TVTab.featured)

            NavigationStack {
                tvOSSitesView
            }
            .tabItem {
                Label("影视源", systemImage: "tv")
            }
            .tag(TVTab.sites)

            NavigationStack {
                DiscoverHubView { title in
                    pendingGlobalSearchQuery = title
                    tvTab = .search
                }
            }
            .tabItem {
                Label("发现", systemImage: "flame")
            }
            .tag(TVTab.discover)

            NavigationStack {
                GlobalSearchView(sites: siteStore.sites, initialQuery: pendingGlobalSearchQuery)
            }
            .tabItem {
                Label("聚合搜索", systemImage: "magnifyingglass")
            }
            .tag(TVTab.search)

            NavigationStack {
                LocalMediaView()
            }
            .tabItem {
                Label("共享影片", systemImage: "desktopcomputer")
            }
            .tag(TVTab.localMedia)

            NavigationStack {
                HistoryListView()
            }
            .tabItem {
                Label("观看历史", systemImage: "clock")
            }
            .tag(TVTab.history)

            NavigationStack {
                FavoritesListView()
            }
            .tabItem {
                Label("我的收藏", systemImage: "heart")
            }
            .tag(TVTab.favorites)

            NavigationStack {
                SiteImportView(siteStore: siteStore)
            }
            .tabItem {
                Label("源管理", systemImage: "square.and.arrow.down")
            }
            .tag(TVTab.settings)
        }
    }

    @ViewBuilder
    private var tvOSSitesView: some View {
        if let site = activeSite ?? siteStore.selectedSite ?? siteStore.sites.first {
            VStack(spacing: 0) {
                HStack(spacing: 16) {
                    Menu {
                        ForEach(siteStore.sites) { item in
                            Button {
                                siteStore.selectedSite = item
                                selection = .site(item)
                            } label: {
                                if item.id == site.id {
                                    Label(item.name, systemImage: "checkmark")
                                } else {
                                    Text(item.name)
                                }
                            }
                        }
                    } label: {
                        Label("当前源：\(site.name)", systemImage: "list.bullet")
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        Task {
                            await VodService.shared.invalidateCache(for: site)
                            await loadSiteConfig()
                        }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)

                    Spacer()
                }
                .padding(.horizontal, 40)
                .padding(.vertical, 12)

                if !isSearchActive, let tabs = appConfig?.tabs, !tabs.isEmpty {
                    tabBar(tabs: tabs, site: site)
                }

                if !isSearchActive, (!filterGroups.isEmpty || !cards.isEmpty) {
                    filterBar(site: site)
                }

                contentArea(site: site)
            }
            .navigationDestination(for: VodCard.self) { card in
                VodDetailView(site: site, card: card)
            }
        } else {
            ContentUnavailableView("暂无站点", systemImage: "tv")
        }
    }
    #endif

    private var activeSite: SiteItem? {
        if case .site(let site) = selection {
            return site
        }
        return nil
    }

    private var sidebar: some View {
        List(selection: $selection) {
            Section("发现与记录") {
                NavigationLink(value: SidebarSelection.featured) {
                    Label("精选追剧", systemImage: "sparkles")
                }
                NavigationLink(value: SidebarSelection.discover) {
                    Label("发现与榜单", systemImage: "flame")
                }
                NavigationLink(value: SidebarSelection.globalSearch) {
                    Label("全网聚合搜索", systemImage: "magnifyingglass")
                }
                NavigationLink(value: SidebarSelection.localMedia) {
                    Label("本地 / 共享影片", systemImage: "desktopcomputer")
                }
                NavigationLink(value: SidebarSelection.history) {
                    Label("观看历史", systemImage: "clock")
                }
                NavigationLink(value: SidebarSelection.favorites) {
                    Label("我的收藏", systemImage: "heart")
                }
            }

            Section {
                if isSitesExpanded {
                    ForEach(siteStore.sites) { site in
                        NavigationLink(value: SidebarSelection.site(site)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(site.name)
                                    .font(.body)
                                Text(site.type == 1 ? "CMS · \(site.api)" : site.api)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("VOD 影视源 (\(siteStore.sites.count))")
                    Spacer()
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isSitesExpanded.toggle()
                        }
                    } label: {
                        Label(
                            isSitesExpanded ? "收起" : "展开",
                            systemImage: isSitesExpanded ? "chevron.down" : "chevron.right"
                        )
                        .font(.caption)
                    }
                    #if os(tvOS)
                    .buttonStyle(.bordered)
                    #else
                    .buttonStyle(.plain)
                    #endif
                    .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("JPlayer")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    ForEach(AppearanceMode.allCases) { mode in
                        Button {
                            appearanceRaw = mode.rawValue
                        } label: {
                            if appearanceRaw == mode.rawValue {
                                Label(mode.label, systemImage: "checkmark")
                            } else {
                                Text(mode.label)
                            }
                        }
                    }
                } label: {
                    Label("外观", systemImage: "circle.lefthalf.filled")
                }

                Button {
                    showSiteImport = true
                } label: {
                    Label("管理源", systemImage: "square.and.arrow.down")
                }
            }
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch selection {
        case .featured:
            NavigationStack {
                FeaturedHomeView(
                    onOpenHistory: { selection = .history },
                    onOpenFavorites: { selection = .favorites },
                    onOpenDiscover: { selection = .discover }
                )
            }
        case .discover:
            NavigationStack {
                DiscoverHubView { title in
                    pendingGlobalSearchQuery = title
                    selection = .globalSearch
                }
            }
        case .globalSearch:
            NavigationStack {
                GlobalSearchView(sites: siteStore.sites, initialQuery: pendingGlobalSearchQuery)
            }
        case .localMedia:
            NavigationStack {
                LocalMediaView()
            }
        case .history:
            NavigationStack {
                HistoryListView()
            }
        case .favorites:
            NavigationStack {
                FavoritesListView()
            }
        case .site(let site):
            siteDetailStack(site: site)
        case nil:
            ContentUnavailableView(
                "未选择站点",
                systemImage: "tv",
                description: Text("请从左侧选择一个站点、全网搜索，或点击右上角导入 JSON 配置。")
            )
        }
    }

    private func siteDetailStack(site: SiteItem) -> some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !isSearchActive, let tabs = appConfig?.tabs, !tabs.isEmpty {
                    tabBar(tabs: tabs, site: site)
                }

                if !isSearchActive, (!filterGroups.isEmpty || !cards.isEmpty) {
                    filterBar(site: site)
                }

                contentArea(site: site)
            }
            .navigationTitle(site.name)
            .searchable(text: $searchText, prompt: "在「\(site.name)」中搜索...")
            .onSubmit(of: .search) {
                Task { await performSearch(site: site) }
            }
            .onChange(of: searchText) { _, newValue in
                if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && isSearchActive {
                    isSearchActive = false
                    Task { await loadCards(site: site, reset: true) }
                }
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task {
                            await VodService.shared.invalidateCache(for: site)
                            await loadSiteConfig()
                        }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                }
            }
            .navigationDestination(for: VodCard.self) { card in
                VodDetailView(site: site, card: card)
            }
        }
    }

    private func tabBar(tabs: [TabItem], site: SiteItem) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(tabs) { tab in
                    let isSelected = selectedTab?.id == tab.id
                    Button {
                        selectedTab = tab
                        selectedFilters = [:]
                        filterGroups = []
                        Task { await loadCards(site: site, reset: true) }
                    } label: {
                        Text(tab.name)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            #if !os(tvOS)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary),
                                in: Capsule()
                            )
                            .foregroundStyle(isSelected ? .white : .primary)
                            #endif
                    }
                    #if os(tvOS)
                    .buttonStyle(.bordered)
                    .tint(isSelected ? .accentColor : nil)
                    #else
                    .buttonStyle(.plain)
                    #endif
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        #if os(tvOS)
        .focusSection()
        #endif
        .background(.regularMaterial)
    }

    private var displayedCards: [VodCard] {
        var result = cards
        if localYearFilter != "全部" {
            let filtered = result.filter { card in
                card.vodPubdate.contains(localYearFilter) ||
                card.vodRemarks.contains(localYearFilter) ||
                card.vodName.contains(localYearFilter)
            }
            result = filtered
        }
        if localRegionFilter != "全部" {
            let shortRegion = localRegionFilter.replacingOccurrences(of: "中国", with: "")
            let filtered = result.filter { card in
                card.vodPubdate.contains(shortRegion) ||
                card.vodRemarks.contains(shortRegion) ||
                card.vodName.contains(shortRegion)
            }
            if !filtered.isEmpty {
                result = filtered
            }
        }
        if localNewestFirst {
            result = result.sorted { lhs, rhs in
                lhs.vodPubdate > rhs.vodPubdate
            }
        }
        return result
    }

    private func filterBar(site: SiteItem) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Button {
                    localNewestFirst.toggle()
                } label: {
                    Label("最新日期", systemImage: localNewestFirst ? "clock.fill" : "clock")
                        .font(.caption.weight(localNewestFirst ? .semibold : .regular))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            localNewestFirst ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 8)
                        )
                }
                #if os(tvOS)
                .buttonStyle(.bordered)
                #endif

                if !filterGroups.contains(where: { $0.key.lowercased().contains("year") || $0.name.contains("年") }) {
                    Menu {
                        ForEach(quickYearOptions, id: \.self) { yr in
                            Button {
                                localYearFilter = yr
                            } label: {
                                if localYearFilter == yr {
                                    Label(yr == "全部" ? "全部年份" : "\(yr) 年", systemImage: "checkmark")
                                } else {
                                    Text(yr == "全部" ? "全部年份" : "\(yr) 年")
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("年份: \(localYearFilter)")
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                        }
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    }
                }

                if !filterGroups.contains(where: { $0.key.lowercased().contains("area") || $0.key.lowercased().contains("region") || $0.name.contains("地区") }) {
                    Menu {
                        ForEach(quickRegionOptions, id: \.self) { region in
                            Button {
                                localRegionFilter = region
                            } label: {
                                if localRegionFilter == region {
                                    Label(region == "全部" ? "全部地区" : region, systemImage: "checkmark")
                                } else {
                                    Text(region == "全部" ? "全部地区" : region)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("地区: \(localRegionFilter)")
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                        }
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    }
                }

                ForEach(filterGroups) { group in
                    Menu {
                        ForEach(group.value) { opt in
                            Button {
                                selectedFilters[group.key] = opt.v
                                Task { await loadCards(site: site, reset: true) }
                            } label: {
                                let current = selectedFilters[group.key] ?? group.initValue ?? ""
                                if current == opt.v {
                                    Label(opt.n, systemImage: "checkmark")
                                } else {
                                    Text(opt.n)
                                }
                            }
                        }
                    } label: {
                        let currentVal = selectedFilters[group.key] ?? group.initValue ?? ""
                        let currentLabel = group.value.first(where: { $0.v == currentVal })?.n ?? group.name
                        HStack(spacing: 4) {
                            Text("\(group.name): \(currentLabel)")
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                        }
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private func contentArea(site: SiteItem) -> some View {
        if isLoadingConfig {
            ProgressView("正在加载站点脚本...")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage, cards.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text(errorMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                Button("重试") {
                    Task { await loadSiteConfig() }
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if cards.isEmpty && !isLoadingCards {
            ContentUnavailableView("暂无内容", systemImage: "film")
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(displayedCards) { card in
                        NavigationLink(value: card) {
                            VodCardCell(card: card)
                        }
                        #if os(tvOS)
                        .buttonStyle(.card)
                        #else
                        .buttonStyle(.plain)
                        #endif
                        .onAppear {
                            if !isSearchActive,
                               hasMorePages,
                               !isLoadingCards,
                               card.id == displayedCards.last?.id {
                                Task { await loadCards(site: site, reset: false) }
                            }
                        }
                    }
                }
                .padding()

                if isLoadingCards {
                    ProgressView()
                        .padding()
                }
            }
        }
    }

    // MARK: - Data Loading

    private func loadSiteConfig() async {
        guard let site = activeSite else { return }
        isLoadingConfig = true
        isSearchActive = false
        searchText = ""
        errorMessage = nil
        cards = []
        filterGroups = []
        selectedFilters = [:]
        localYearFilter = "全部"
        localRegionFilter = "全部"
        localNewestFirst = false
        appConfig = nil
        selectedTab = nil

        do {
            let config = try await VodService.shared.getConfig(for: site)
            appConfig = config
            selectedTab = config.tabs.first
            isLoadingConfig = false
            await loadCards(site: site, reset: true)
        } catch {
            errorMessage = error.localizedDescription
            isLoadingConfig = false
        }
    }

    private func loadCards(site: SiteItem, reset: Bool) async {
        guard let tab = selectedTab else { return }
        if reset {
            currentPage = 1
            hasMorePages = true
            cards = []
        }
        guard hasMorePages else { return }

        isLoadingCards = true
        errorMessage = nil
        do {
            let response = try await VodService.shared.getCards(
                for: site,
                tab: tab,
                page: currentPage,
                filters: selectedFilters
            )
            if let filters = response.filter, !filters.isEmpty {
                filterGroups = filters
            }
            if reset {
                cards = response.list
            } else {
                let existingIds = Set(cards.map(\.id))
                let newItems = response.list.filter { !existingIds.contains($0.id) }
                cards.append(contentsOf: newItems)
            }
            hasMorePages = !response.list.isEmpty
            if hasMorePages {
                currentPage += 1
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoadingCards = false
    }

    private func performSearch(site: SiteItem) async {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        isSearchActive = true
        isLoadingCards = true
        errorMessage = nil
        cards = []

        do {
            let response = try await VodService.shared.search(for: site, keyword: query, page: 1)
            cards = response.list
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoadingCards = false
    }
}

private struct VodCardCell: View {
    let card: VodCard

    var body: some View {
        VodPosterCardView(
            title: card.vodName,
            imageURL: card.vodPic,
            bottomRightBadge: card.vodRemarks.isEmpty ? nil : card.vodRemarks
        )
    }
}
