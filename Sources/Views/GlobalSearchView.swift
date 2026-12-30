import SwiftUI

struct GlobalSearchHit: Identifiable, Hashable {
    var id: String { "\(site.id)|\(card.id)" }
    let site: SiteItem
    let card: VodCard
}

struct GlobalSearchView: View {
    let sites: [SiteItem]
    var initialQuery: String? = nil

    @State private var library = LibraryStore.shared
    @State private var query = ""
    @State private var activeSearchKeyword = ""
    @State private var isSearching = false
    @State private var isRecommendingAI = false
    @State private var aiResult: AIRecommendationResult?
    @State private var aiTask: Task<Void, Never>?
    @State private var completedCount = 0
    @State private var totalCount = 0
    @State private var hits: [GlobalSearchHit] = []
    @State private var personWorks: [String] = []
    @State private var matchedSitesCount = 0
    @State private var searchTask: Task<Void, Never>?
    #if os(tvOS)
    @State private var showQRSearchSheet = false
    @State private var remoteServer = LANRemoteSearchServer.shared
    #endif

    private let columns = VodPosterCardView.gridColumns

    var body: some View {
        VStack(spacing: 0) {
            searchHeader

            Divider()

            if isRecommendingAI || aiResult != nil {
                aiRecommendationSection
                Divider()
            }

            if !personWorks.isEmpty {
                personWorksBar
                Divider()
            }

            if hits.isEmpty && !isSearching {
                idleContent
            } else if hits.isEmpty && isSearching {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在并发搜索 \(completedCount)/\(totalCount) 个源...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(hits) { hit in
                            NavigationLink(value: hit) {
                                GlobalHitCell(hit: hit)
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
        .navigationTitle("全网聚合搜索")
        .navigationDestination(for: GlobalSearchHit.self) { hit in
            VodDetailView(site: hit.site, card: hit.card)
        }
        .onAppear {
            #if os(tvOS)
            remoteServer.onReceiveQuery = { keyword, isAI in
                query = keyword
                showQRSearchSheet = false
                if isAI {
                    startAIRecommend()
                } else {
                    startSearch()
                }
            }
            remoteServer.start()
            #endif
            if let initialQuery, !initialQuery.isEmpty, query != initialQuery {
                query = initialQuery
                startSearch()
            }
        }
        .onChange(of: initialQuery) { _, newValue in
            if let newValue, !newValue.isEmpty, query != newValue {
                query = newValue
                startSearch()
            }
        }
        .onDisappear {
            searchTask?.cancel()
            aiTask?.cancel()
        }
        #if os(tvOS)
        .sheet(isPresented: $showQRSearchSheet) {
            TVQRSearchSheetView(server: remoteServer) {
                showQRSearchSheet = false
            }
        }
        #endif
    }

    @ViewBuilder
    private var idleContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 12) {
                    Label("AI 灵感片单（直接提问或点击试试）", systemImage: "sparkles")
                        .font(.headline)

                    let aiPrompts = [
                        "近期热门国产电影",
                        "高分悬疑美剧",
                        "最新豆瓣高分韩剧",
                        "口碑高分动漫",
                        "轻松下饭喜剧",
                        "经典科幻电影"
                    ]
                    #if os(tvOS)
                    let aiCols = [GridItem(.adaptive(minimum: 260), spacing: 18)]
                    #else
                    let aiCols = [GridItem(.adaptive(minimum: 150), spacing: 10)]
                    #endif
                    LazyVGrid(columns: aiCols, spacing: 10) {
                        ForEach(aiPrompts, id: \.self) { prompt in
                            Button {
                                query = prompt
                                startAIRecommend()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "sparkles")
                                        .font(.caption)
                                    Text(prompt)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }

                if !library.searchHistory.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Label("历史搜索记录", systemImage: "clock.arrow.circlepath")
                                .font(.headline)
                            Spacer()
                            Button("清空", role: .destructive) {
                                library.clearSearchHistory()
                            }
                            .font(.caption)
                        }

                        #if os(tvOS)
                        let chipColumns = [GridItem(.adaptive(minimum: 220), spacing: 18)]
                        #else
                        let chipColumns = [GridItem(.adaptive(minimum: 120), spacing: 10)]
                        #endif
                        LazyVGrid(columns: chipColumns, spacing: 12) {
                            ForEach(library.searchHistory, id: \.self) { term in
                                #if os(tvOS)
                                Button {
                                    query = term
                                    startSearch()
                                } label: {
                                    Text(term)
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                                .contextMenu {
                                    Button("删除", role: .destructive) {
                                        library.removeSearchQuery(term)
                                    }
                                }
                                #else
                                HStack(spacing: 6) {
                                    Button {
                                        query = term
                                        startSearch()
                                    } label: {
                                        Text(term)
                                            .lineLimit(1)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        library.removeSearchQuery(term)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(.secondary)
                                            .font(.caption)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                                #endif
                            }
                        }
                    }
                    #if os(tvOS)
                    .focusSection()
                    #endif
                }
            }
            .padding()
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }

    private var personWorksBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Label("相关代表作：", systemImage: "person.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                ForEach(personWorks, id: \.self) { title in
                    Button {
                        query = title
                        startSearch()
                    } label: {
                        Text(title)
                            .font(.caption)
                            #if !os(tvOS)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.quaternary, in: Capsule())
                            #endif
                    }
                    #if os(tvOS)
                    .buttonStyle(.bordered)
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
    }

    private var searchHeader: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                TextField("输入片名、演员，或问 AI「近期热门国产电影」...", text: $query)
                    #if !os(tvOS)
                    .textFieldStyle(.roundedBorder)
                    #endif
                    .onSubmit {
                        startSearch()
                    }

                if isSearching {
                    Button("停止") {
                        searchTask?.cancel()
                        isSearching = false
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button("搜索") {
                        startSearch()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Button {
                    startAIRecommend()
                } label: {
                    Label("AI荐片", systemImage: "sparkles")
                }
                .buttonStyle(.bordered)
                .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isRecommendingAI)

                #if os(tvOS)
                Button {
                    showQRSearchSheet = true
                } label: {
                    Label("扫码搜片", systemImage: "qrcode")
                }
                .buttonStyle(.bordered)

                if !library.searchHistory.isEmpty {
                    Menu("历史记录") {
                        ForEach(library.searchHistory, id: \.self) { term in
                            Button(term) {
                                query = term
                                startSearch()
                            }
                        }
                        Divider()
                        Button("清空历史", role: .destructive) {
                            library.clearSearchHistory()
                        }
                    }
                    .buttonStyle(.bordered)
                }
                #endif
            }

            if isSearching || totalCount > 0 {
                HStack {
                    if isSearching {
                        ProgressView()
                            .controlSize(.small)
                        Text("进度：\(completedCount)/\(totalCount) 个站点")
                    } else {
                        Text("已完成：\(completedCount)/\(totalCount) 个站点")
                    }
                    Spacer()
                    Text("命中 \(matchedSitesCount) 个源，共 \(hits.count) 条结果")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(.regularMaterial)
    }

    @ViewBuilder
    private var aiRecommendationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(
                    isRecommendingAI ? "AI 正在为你挑选片单..." : (aiResult?.summary ?? "AI 推荐片单"),
                    systemImage: "sparkles"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)

                Spacer()

                if !isRecommendingAI {
                    Button("收起") {
                        aiResult = nil
                    }
                    .font(.caption)
                    .buttonStyle(.bordered)
                }
            }

            if isRecommendingAI {
                ProgressView()
                    .padding(.vertical, 8)
            } else if let items = aiResult?.items, !items.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(items) { item in
                            Button {
                                query = item.title
                                startSearch()
                            } label: {
                                HStack(spacing: 10) {
                                    if let cover = item.coverURL, !cover.isEmpty {
                                        RemotePosterImage(urlString: cover)
                                            .frame(width: 48, height: 68)
                                            .clipShape(RoundedRectangle(cornerRadius: 6))
                                    }
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Text(item.title)
                                                .font(.subheadline.weight(.semibold))
                                                .lineLimit(1)
                                            if !item.rating.isEmpty {
                                                Text("★ \(item.rating)")
                                                    .font(.caption2.weight(.bold))
                                                    .foregroundStyle(.orange)
                                            }
                                        }
                                        if !item.reason.isEmpty {
                                            Text(item.reason)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(2)
                                        }
                                    }
                                    .frame(maxWidth: 190, alignment: .leading)
                                }
                                .padding(8)
                                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
                            }
                            #if os(tvOS)
                            .buttonStyle(.card)
                            #else
                            .buttonStyle(.plain)
                            #endif
                        }
                    }
                    .padding(.vertical, 2)
                }
                #if os(tvOS)
                .focusSection()
                #endif
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private func startAIRecommend() {
        let prompt = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }

        aiTask?.cancel()
        isRecommendingAI = true
        aiResult = nil
        aiTask = Task {
            let result = await AIMovieRecommenderService.shared.recommend(prompt: prompt)
            if !Task.isCancelled {
                aiResult = result
                isRecommendingAI = false
            }
        }
    }

    private func startSearch() {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }

        library.addSearchQuery(keyword)
        searchTask?.cancel()
        activeSearchKeyword = keyword
        hits = []
        personWorks = []
        completedCount = 0
        matchedSitesCount = 0
        totalCount = sites.count
        isSearching = true

        let targetSites = sites
        searchTask = Task {
            async let worksTask = DoubanMetadataService.shared.fetchWorksForPersonOrQuery(keyword)

            await searchSites(targetSites, for: keyword)

            let relatedTitles = await worksTask
            if !Task.isCancelled {
                personWorks = relatedTitles
            }

            // If direct keyword search returned few results (e.g. searching an actor/director name),
            // automatically search the top representative titles across VOD sites.
            if !Task.isCancelled, hits.count < 6, !relatedTitles.isEmpty {
                for title in relatedTitles.prefix(3) where title != keyword {
                    if Task.isCancelled { break }
                    await searchSites(targetSites, for: title, resetProgress: false)
                }
            }

            if !Task.isCancelled {
                isSearching = false
            }
        }
    }

    private func searchSites(_ targetSites: [SiteItem], for keyword: String, resetProgress: Bool = true) async {
        if resetProgress {
            completedCount = 0
            totalCount = targetSites.count
        }
        let maxConcurrency = 8
        var seenHitIds = Set(hits.map(\.id))

        await withTaskGroup(of: (SiteItem, [VodCard]).self) { group in
            var iterator = targetSites.makeIterator()
            for _ in 0..<maxConcurrency {
                if let next = iterator.next() {
                    group.addTask {
                        await searchSingleSite(next, keyword: keyword)
                    }
                }
            }

            for await (site, cards) in group {
                if Task.isCancelled { break }
                if resetProgress {
                    completedCount += 1
                }
                if !cards.isEmpty {
                    let newHits = cards.map { GlobalSearchHit(site: site, card: $0) }
                        .filter { seenHitIds.insert($0.id).inserted }
                    if !newHits.isEmpty {
                        matchedSitesCount += 1
                        hits.append(contentsOf: newHits)
                        sortHits(primaryKeyword: activeSearchKeyword.isEmpty ? keyword : activeSearchKeyword)
                    }
                }
                if let next = iterator.next() {
                    group.addTask {
                        await searchSingleSite(next, keyword: keyword)
                    }
                }
            }
        }
    }

    private func sortHits(primaryKeyword: String) {
        let keyNorm = normalizeForMatch(primaryKeyword)
        let keyCompact = compactForMatch(primaryKeyword)
        guard !keyNorm.isEmpty else { return }

        hits = hits.enumerated()
            .sorted { lhs, rhs in
                let lRank = matchScore(title: lhs.element.card.vodName, keyNorm: keyNorm, keyCompact: keyCompact)
                let rRank = matchScore(title: rhs.element.card.vodName, keyNorm: keyNorm, keyCompact: keyCompact)
                if lRank.tier != rRank.tier {
                    return lRank.tier < rRank.tier
                }
                if lRank.lengthDiff != rRank.lengthDiff {
                    return lRank.lengthDiff < rRank.lengthDiff
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    private func matchScore(title: String, keyNorm: String, keyCompact: String) -> (tier: Int, lengthDiff: Int) {
        let tNorm = normalizeForMatch(title)
        let tCompact = compactForMatch(title)
        let diff = abs(tCompact.count - keyCompact.count)

        if tNorm == keyNorm || (!keyCompact.isEmpty && tCompact == keyCompact) {
            return (0, diff)
        }
        if tNorm.hasPrefix(keyNorm) || (!keyCompact.isEmpty && tCompact.hasPrefix(keyCompact)) {
            return (1, diff)
        }
        if tNorm.contains(keyNorm) || (!keyCompact.isEmpty && tCompact.contains(keyCompact)) {
            return (2, diff)
        }
        return (3, diff)
    }

    private func normalizeForMatch(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }

    private func compactForMatch(_ text: String) -> String {
        let scalars = normalizeForMatch(text).unicodeScalars.filter {
            !CharacterSet.whitespacesAndNewlines.contains($0) &&
            !CharacterSet.punctuationCharacters.contains($0)
        }
        return String(String.UnicodeScalarView(scalars))
    }

    private func searchSingleSite(_ site: SiteItem, keyword: String) async -> (SiteItem, [VodCard]) {
        do {
            let response = try await VodService.shared.search(for: site, keyword: keyword, page: 1)
            return (site, response.list)
        } catch {
            return (site, [])
        }
    }
}

private struct GlobalHitCell: View {
    let hit: GlobalSearchHit

    var body: some View {
        VodPosterCardView(
            title: hit.card.vodName,
            imageURL: hit.card.vodPic,
            topLeftBadge: hit.site.name,
            topLeftBadgeColor: .blue.opacity(0.85),
            bottomRightBadge: hit.card.vodRemarks.isEmpty ? nil : hit.card.vodRemarks
        )
    }
}

#if os(tvOS)
private struct TVQRSearchSheetView: View {
    let server: LANRemoteSearchServer
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 56) {
            ZStack {
                if let urlString = server.serverURL,
                   let qrImage = QRCodeGenerator.generate(from: urlString) {
                    Image(uiImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 300, height: 300)
                        .padding(18)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 24))
                } else {
                    VStack(spacing: 16) {
                        if let error = server.errorMessage {
                            Image(systemName: "wifi.exclamationmark")
                                .font(.system(size: 56))
                                .foregroundStyle(.orange)
                            Text(error)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 260)
                        } else {
                            ProgressView()
                                .scaleEffect(1.3)
                            Text("正在启动本地扫码服务...")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 336, height: 336)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 24))
                }
            }

            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Label("手机扫码搜片", systemImage: "qrcode.viewfinder")
                        .font(.title.bold())
                    Text("支持 Android、iPhone 或电脑浏览器（需与 Apple TV 连接同一 Wi-Fi）。")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }

                if let urlString = server.serverURL {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("也可在浏览器直接打开：")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Text(urlString)
                            .font(.system(.title3, design: .monospaced).weight(.semibold))
                            .foregroundStyle(.yellow)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(server.isRunning ? Color.green : Color.orange)
                            .frame(width: 12, height: 12)
                        Text(server.isRunning ? "服务运行中 · 等待手机推送" : "服务未就绪")
                            .font(.callout.weight(.medium))
                    }

                    if let last = server.lastReceivedQuery, !last.isEmpty {
                        Text("最近收到：「\(last)」")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }

                    Text("小技巧：在手机浏览器中收藏该网页，下次直接点开即可重复向电视推送片名或 AI 提问。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 16) {
                    Button {
                        server.restart()
                    } label: {
                        Label("重启服务", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)

                    Button("关闭") {
                        onClose()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.top, 8)
            }
            .frame(maxWidth: 580, alignment: .leading)
        }
        .padding(60)
        .onAppear {
            server.start()
        }
    }
}
#endif
