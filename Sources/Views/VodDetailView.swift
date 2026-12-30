import SwiftUI

struct VodDetailView: View {
    let site: SiteItem
    let card: VodCard

    @State private var library = LibraryStore.shared
    @State private var activeSite: SiteItem
    @State private var activeCard: VodCard

    @State private var metadata: VodDetailMetadata?
    @State private var isIntroExpanded = false
    @State private var groups: [TrackGroup] = []
    @State private var selectedGroupIndex = 0
    @State private var selectedChunkIndex = 0
    @State private var isLoadingTracks = true
    @State private var isResolvingPlay = false
    @State private var errorMessage: String?
    @State private var activePlayback: PlaybackRequest?
    @State private var currentTrackIndex: Int?
    @State private var showSourceSwitcher = false
    @State private var personSearchQuery: PersonSearchQuery?

    private let skipOptions: [Double] = [0, 30, 60, 90, 120, 150]

    init(site: SiteItem, card: VodCard) {
        self.site = site
        self.card = card
        _activeSite = State(initialValue: site)
        _activeCard = State(initialValue: card)
    }

    var body: some View {
        ZStack {
            backdropLayer

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    headerSection
                        #if os(tvOS)
                        .focusSection()
                        #endif

                    if let metadata {
                        creditsAndIntroSection(metadata)
                            #if os(tvOS)
                            .focusSection()
                            #endif
                    }

                    skipControlBar
                        #if os(tvOS)
                        .focusSection()
                        #endif

                    Divider()
                        .overlay(.white.opacity(0.2))

                    if isLoadingTracks {
                        ProgressView("正在加载选集...")
                            .tint(.white)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 160)
                    } else if let errorMessage {
                        VStack(spacing: 12) {
                            Text(errorMessage)
                                .foregroundStyle(.red)
                            HStack(spacing: 12) {
                                Button("重试") {
                                    Task { await loadTracks() }
                                }
                                .buttonStyle(.bordered)

                                Button("换其他源") {
                                    showSourceSwitcher = true
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 120)
                    } else if groups.isEmpty {
                        ContentUnavailableView("暂无播放源", systemImage: "film.stack")
                    } else {
                        tracksSection
                    }
                }
                #if os(tvOS)
                .padding(.horizontal, 48)
                .padding(.vertical, 32)
                #else
                .padding()
                #endif
            }
        }
        .preferredColorScheme(.dark)
        .navigationTitle(activeCard.vodName)
        .overlay {
            if isResolvingPlay {
                ZStack {
                    Color.black.opacity(0.35).ignoresSafeArea()
                    ProgressView("正在解析播放地址...")
                        .padding(20)
                        .background(Color(white: 0.16), in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .sheet(isPresented: $showSourceSwitcher) {
            SourceSwitcherSheet(
                keyword: activeCard.vodName,
                currentSiteId: activeSite.id
            ) { newSite, newCard in
                activeSite = newSite
                activeCard = newCard
                currentTrackIndex = nil
                selectedGroupIndex = 0
                selectedChunkIndex = 0
                metadata = nil
                Task {
                    await loadMetadata()
                    await loadTracks()
                }
            }
        }
        .sheet(item: $personSearchQuery) { item in
            NavigationStack {
                GlobalSearchView(sites: SiteStore.shared.sites, initialQuery: item.name)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { personSearchQuery = nil }
                        }
                    }
            }
            #if os(macOS)
            .frame(minWidth: 760, minHeight: 540)
            #endif
        }
        #if os(iOS) || os(tvOS)
        .fullScreenCover(item: $activePlayback) { playback in
            playerSheetContent(playback)
        }
        #else
        .sheet(item: $activePlayback) { playback in
            playerSheetContent(playback)
        }
        #endif
        .task(id: "\(activeSite.id)|\(activeCard.id)") {
            await loadMetadata()
            await loadTracks()
        }
        .onChange(of: selectedGroupIndex) { _, _ in
            selectedChunkIndex = 0
        }
    }

    private var backdropLayer: some View {
        let baseDark = Color(red: 0.06, green: 0.06, blue: 0.08)
        return ZStack(alignment: .topTrailing) {
            baseDark

            // Sepia-style right-side full-bleed hero artwork with smooth gradient fade (zero blur overhead)
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                RemotePosterImage(urlString: metadata?.backdropURL ?? activeCard.vodPic)
                    .frame(maxWidth: 1150, maxHeight: 760)
                    .clipped()
                    .opacity(0.55)
                    .overlay {
                        LinearGradient(
                            colors: [baseDark, baseDark.opacity(0.55), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    }
                    .overlay {
                        LinearGradient(
                            colors: [.clear, baseDark.opacity(0.45), baseDark],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    @ViewBuilder
    private func playerSheetContent(_ playback: PlaybackRequest) -> some View {
        VideoPlayerView(
            request: playback,
            onPreviousEpisode: canPlayPrevious ? { playOffset(-1) } : nil,
            onNextEpisode: canPlayNext ? { playOffset(1) } : nil,
            onProgress: { position, duration in
                guard let trackIdx = currentTrackIndex else { return }
                library.recordProgress(
                    site: activeSite,
                    card: activeCard,
                    episodeName: playback.episodeName,
                    groupIndex: selectedGroupIndex,
                    trackIndex: trackIdx,
                    positionSeconds: position,
                    durationSeconds: duration
                )
            }
        )
    }

    private var headerSection: some View {
        let savedHistory = library.historyItem(site: activeSite, card: activeCard)
        let hasResume = savedHistory != nil && savedHistory!.groupIndexValid(in: groups)
        let totalEpisodes = (selectedGroupIndex < groups.count) ? groups[selectedGroupIndex].tracks.count : 0

        return HStack(alignment: .top, spacing: 22) {
            #if !os(tvOS)
            RemotePosterImage(urlString: activeCard.vodPic)
                .frame(width: 145, height: 215)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay {
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(.white.opacity(0.14), lineWidth: 1)
                }
            #endif

            VStack(alignment: .leading, spacing: 12) {
                Text(activeCard.vodName)
                    #if os(tvOS)
                    .font(.system(size: 50, weight: .bold))
                    #else
                    .font(.title2.bold())
                    #endif
                    .foregroundStyle(.white)

                HStack(spacing: 10) {
                    if totalEpisodes > 1 {
                        Text("全 \(totalEpisodes) 集")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.92))
                    } else if !activeCard.vodRemarks.isEmpty {
                        Text(activeCard.vodRemarks)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.92))
                    }

                    if let rate = metadata?.rating {
                        Label(rate, systemImage: "star.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.yellow)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.white.opacity(0.14), in: Capsule())
                    }

                    if let year = metadata?.year, !year.isEmpty {
                        Text(year)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.75))
                    } else if !activeCard.vodPubdate.isEmpty {
                        Text(activeCard.vodPubdate)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.75))
                    }

                    Text("来源：\(activeSite.name)")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.white.opacity(0.1), in: Capsule())
                }

                if let meta = metadata, (!meta.genres.isEmpty || !meta.countries.isEmpty) {
                    let tags = (meta.countries + meta.genres).joined(separator: " · ")
                    Text(tags)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                }

                HStack(spacing: 12) {
                    if let saved = savedHistory, hasResume {
                        Button {
                            selectedGroupIndex = saved.lastGroupIndex
                            Task {
                                await playTrack(at: saved.lastTrackIndex, resumeSeconds: saved.positionSeconds)
                            }
                        } label: {
                            Label("继续播放 \(saved.lastEpisodeName)", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            Task { await playTrack(at: 0, resumeSeconds: 0) }
                        } label: {
                            Label("从头播放", systemImage: "arrow.counterclockwise")
                        }
                        .buttonStyle(.bordered)
                    } else if totalEpisodes > 0 {
                        Button {
                            Task { await playTrack(at: 0, resumeSeconds: 0) }
                        } label: {
                            Label("立即播放", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    let isFav = library.isFavorite(site: activeSite, card: activeCard)
                    Button {
                        library.toggleFavorite(site: activeSite, card: activeCard)
                    } label: {
                        Label(isFav ? "已收藏" : "收藏", systemImage: isFav ? "heart.fill" : "heart")
                    }
                    .buttonStyle(.bordered)
                    .tint(isFav ? .pink : .white.opacity(0.85))

                    Button {
                        showSourceSwitcher = true
                    } label: {
                        Label("换源", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.top, 4)
            }
            #if os(tvOS)
            .frame(maxWidth: 960, alignment: .leading)
            #endif

            Spacer()
        }
    }

    @ViewBuilder
    private func creditsAndIntroSection(_ meta: VodDetailMetadata) -> some View {
        let hasCredits = !meta.directors.isEmpty || !meta.writers.isEmpty || !meta.actors.isEmpty
        let hasIntro = !(meta.intro ?? "").isEmpty

        if hasCredits || hasIntro {
            VStack(alignment: .leading, spacing: 10) {
                if !meta.directors.isEmpty {
                    creditRow(title: "导演", names: meta.directors)
                }
                if !meta.writers.isEmpty {
                    creditRow(title: "编剧", names: meta.writers)
                }
                if !meta.actors.isEmpty {
                    creditRow(title: "主演", names: meta.actors)
                }
                if let intro = meta.intro, !intro.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(intro)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(isIntroExpanded ? nil : 3)

                        Button(isIntroExpanded ? "收起简介" : "展开简介") {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isIntroExpanded.toggle()
                            }
                        }
                        .font(.caption)
                        .buttonStyle(.plain)
                        .foregroundStyle(.blue)
                    }
                    .padding(.top, 2)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func creditRow(title: String, names: [String]) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.65))
                .frame(width: 36, alignment: .leading)
                .padding(.top, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(names, id: \.self) { name in
                        Button {
                            personSearchQuery = PersonSearchQuery(name: name)
                        } label: {
                            Text(name)
                                .font(.caption)
                                #if !os(tvOS)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(.white.opacity(0.14), in: Capsule())
                                #endif
                        }
                        #if os(tvOS)
                        .buttonStyle(.bordered)
                        #else
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                        #endif
                    }
                }
            }
        }
    }

    private var skipControlBar: some View {
        let cfg = library.skipConfig(for: activeCard.vodName)
        return HStack(spacing: 12) {
            Menu {
                ForEach(skipOptions, id: \.self) { sec in
                    Button {
                        var updated = cfg
                        updated.skipIntroSeconds = sec
                        library.setSkipConfig(updated, for: activeCard.vodName)
                    } label: {
                        let label = sec == 0 ? "不跳过" : "\(Int(sec)) 秒"
                        if cfg.skipIntroSeconds == sec {
                            Label(label, systemImage: "checkmark")
                        } else {
                            Text(label)
                        }
                    }
                }
            } label: {
                let text = cfg.skipIntroSeconds > 0 ? "片头跳过 \(Int(cfg.skipIntroSeconds))s" : "跳过片头"
                Label(text, systemImage: "forward.frame")
            }
            .buttonStyle(.bordered)

            Menu {
                ForEach(skipOptions, id: \.self) { sec in
                    Button {
                        var updated = cfg
                        updated.skipOutroSeconds = sec
                        library.setSkipConfig(updated, for: activeCard.vodName)
                    } label: {
                        let label = sec == 0 ? "不跳过" : "\(Int(sec)) 秒"
                        if cfg.skipOutroSeconds == sec {
                            Label(label, systemImage: "checkmark")
                        } else {
                            Text(label)
                        }
                    }
                }
            } label: {
                let text = cfg.skipOutroSeconds > 0 ? "片尾跳过 \(Int(cfg.skipOutroSeconds))s" : "跳过片尾"
                Label(text, systemImage: "backward.frame")
            }
            .buttonStyle(.bordered)

            Button {
                library.autoPlayNextEpisode.toggle()
            } label: {
                Label(
                    library.autoPlayNextEpisode ? "自动连播：开" : "自动连播：关",
                    systemImage: library.autoPlayNextEpisode ? "play.circle.fill" : "play.circle"
                )
            }
            .buttonStyle(.bordered)
            .tint(library.autoPlayNextEpisode ? .accentColor : .secondary)

            Spacer()
        }
    }

    @ViewBuilder
    private var tracksSection: some View {
        if groups.count > 1 {
            Picker("播放分组", selection: $selectedGroupIndex) {
                ForEach(groups.indices, id: \.self) { idx in
                    Text(groups[idx].title).tag(idx)
                }
            }
            .pickerStyle(.segmented)
        } else if let first = groups.first {
            Text(first.title)
                .font(.headline)
                .foregroundStyle(.white)
        }

        if selectedGroupIndex < groups.count {
            let tracks = groups[selectedGroupIndex].tracks
            let chunkSize = 50
            let chunkCount = max(1, (tracks.count + chunkSize - 1) / chunkSize)
            let safeChunk = min(selectedChunkIndex, chunkCount - 1)
            let startIdx = safeChunk * chunkSize
            let endIdx = min(tracks.count, startIdx + chunkSize)
            let visibleIndices = Array(startIdx..<endIdx)

            if chunkCount > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(0..<chunkCount, id: \.self) { cIdx in
                            let cStart = cIdx * chunkSize + 1
                            let cEnd = min(tracks.count, (cIdx + 1) * chunkSize)
                            let isSelected = (cIdx == safeChunk)
                            Button {
                                selectedChunkIndex = cIdx
                            } label: {
                                Text("\(cStart)-\(cEnd)")
                                    .font(.subheadline.weight(isSelected ? .bold : .medium))
                                    .foregroundStyle(isSelected ? .yellow : .white.opacity(0.85))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 6)
                                    .overlay {
                                        if isSelected {
                                            Capsule().stroke(.yellow.opacity(0.85), lineWidth: 1.5)
                                        }
                                    }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.vertical, 4)
                }
                #if os(tvOS)
                .focusSection()
                #endif
            }

            #if os(tvOS)
            let cols = 5
            let rowCount = (visibleIndices.count + cols - 1) / cols
            VStack(alignment: .leading, spacing: 18) {
                ForEach(0..<rowCount, id: \.self) { row in
                    HStack(spacing: 18) {
                        ForEach(0..<cols, id: \.self) { col in
                            let pos = row * cols + col
                            if pos < visibleIndices.count {
                                let idx = visibleIndices[pos]
                                let track = tracks[idx]
                                Button {
                                    Task { await playTrack(at: idx, resumeSeconds: 0) }
                                } label: {
                                    Text(track.name)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                        .frame(maxWidth: .infinity, minHeight: 54)
                                }
                                .buttonStyle(.bordered)
                                .tint(currentTrackIndex == idx ? .yellow : .white.opacity(0.75))
                            } else {
                                Color.clear
                                    .frame(maxWidth: .infinity, minHeight: 54)
                            }
                        }
                    }
                }
            }
            .focusSection()
            #else
            let epColumns = [GridItem(.adaptive(minimum: 110), spacing: 10)]
            LazyVGrid(columns: epColumns, spacing: 12) {
                ForEach(visibleIndices, id: \.self) { idx in
                    let track = tracks[idx]
                    Button {
                        Task { await playTrack(at: idx, resumeSeconds: 0) }
                    } label: {
                        Text(track.name)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.bordered)
                    .tint(currentTrackIndex == idx ? .yellow : .white.opacity(0.75))
                }
            }
            #endif
        }
    }

    private var canPlayPrevious: Bool {
        guard let idx = currentTrackIndex else { return false }
        return idx > 0
    }

    private var canPlayNext: Bool {
        guard let idx = currentTrackIndex, selectedGroupIndex < groups.count else { return false }
        return idx + 1 < groups[selectedGroupIndex].tracks.count
    }

    private func playOffset(_ delta: Int) {
        guard let idx = currentTrackIndex else { return }
        let target = idx + delta
        Task { await playTrack(at: target, resumeSeconds: 0) }
    }

    private func loadMetadata() async {
        metadata = await DoubanMetadataService.shared.fetchDetailMetadata(title: activeCard.vodName)
    }

    private func loadTracks() async {
        isLoadingTracks = true
        errorMessage = nil
        do {
            let response = try await VodService.shared.getTracks(for: activeSite, card: activeCard)
            groups = response.list.filter { !$0.tracks.isEmpty }
            if let saved = library.historyItem(site: activeSite, card: activeCard),
               saved.groupIndexValid(in: groups) {
                selectedGroupIndex = saved.lastGroupIndex
                currentTrackIndex = saved.lastTrackIndex
            } else {
                selectedGroupIndex = 0
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoadingTracks = false
    }

    private func playTrack(at index: Int, resumeSeconds: Double) async {
        guard selectedGroupIndex < groups.count else { return }
        let tracks = groups[selectedGroupIndex].tracks
        guard index >= 0, index < tracks.count else { return }

        let track = tracks[index]
        isResolvingPlay = true
        errorMessage = nil
        do {
            let playInfo = try await VodService.shared.getPlayinfo(for: activeSite, track: track)
            if playInfo.urls.isEmpty {
                errorMessage = "未解析到可用播放地址"
            } else {
                currentTrackIndex = index
                let skipCfg = library.skipConfig(for: activeCard.vodName)
                activePlayback = PlaybackRequest(
                    title: activeCard.vodName,
                    episodeName: track.name,
                    playInfo: playInfo,
                    initialPositionSeconds: resumeSeconds,
                    skipIntroSeconds: skipCfg.skipIntroSeconds,
                    skipOutroSeconds: skipCfg.skipOutroSeconds,
                    autoPlayNext: library.autoPlayNextEpisode
                )
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isResolvingPlay = false
    }
}

private struct PersonSearchQuery: Identifiable {
    let id = UUID()
    let name: String
}

private struct SourceSwitcherSheet: View {
    let keyword: String
    let currentSiteId: String
    let onSelect: (SiteItem, VodCard) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var siteStore = SiteStore.shared
    @State private var results: [(SiteItem, VodCard)] = []
    @State private var completedCount = 0
    @State private var isSearching = true

    var body: some View {
        NavigationStack {
            List {
                if isSearching && results.isEmpty {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("正在全网搜索「\(keyword)」可用源 (\(completedCount)/\(siteStore.sites.count))...")
                    }
                }

                ForEach(Array(results.enumerated()), id: \.offset) { _, pair in
                    let (hitSite, hitCard) = pair
                    Button {
                        onSelect(hitSite, hitCard)
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(hitSite.name)
                                        .font(.headline)
                                    if hitSite.id == currentSiteId {
                                        Text("当前源")
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(.blue.opacity(0.2), in: Capsule())
                                    }
                                }
                                Text(hitCard.vodName)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !hitCard.vodRemarks.isEmpty {
                                Text(hitCard.vodRemarks)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("切换播放源")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task {
                await searchAllSources()
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 460)
        #endif
    }

    private func searchAllSources() async {
        let sites = siteStore.sites
        isSearching = true
        completedCount = 0
        results = []

        await withTaskGroup(of: (SiteItem, [VodCard]).self) { group in
            let maxConcurrency = 8
            var iterator = sites.makeIterator()
            for _ in 0..<maxConcurrency {
                if let next = iterator.next() {
                    group.addTask {
                        let cards = (try? await VodService.shared.search(for: next, keyword: keyword, page: 1).list) ?? []
                        return (next, cards)
                    }
                }
            }

            for await (site, cards) in group {
                completedCount += 1
                if !cards.isEmpty {
                    for card in cards.prefix(3) {
                        results.append((site, card))
                    }
                }
                if let next = iterator.next() {
                    group.addTask {
                        let cards = (try? await VodService.shared.search(for: next, keyword: keyword, page: 1).list) ?? []
                        return (next, cards)
                    }
                }
            }
        }
        isSearching = false
    }
}

private extension WatchHistoryItem {
    func groupIndexValid(in groups: [TrackGroup]) -> Bool {
        lastGroupIndex >= 0 && lastGroupIndex < groups.count &&
        lastTrackIndex >= 0 && lastTrackIndex < groups[lastGroupIndex].tracks.count
    }
}
