import SwiftUI

private struct FeaturedNavTarget: Hashable {
    let site: SiteItem
    let card: VodCard
}

struct FeaturedHomeView: View {
    let onOpenHistory: () -> Void
    let onOpenFavorites: () -> Void
    let onOpenDiscover: () -> Void

    @State private var library = LibraryStore.shared
    private let baseDark = Color(red: 0.06, green: 0.06, blue: 0.08)

    var body: some View {
        ZStack {
            baseDark.ignoresSafeArea()

            if library.history.isEmpty && library.favorites.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        if let hero = library.history.first {
                            heroCard(hero)
                                #if os(tvOS)
                                .focusSection()
                                #endif
                        }

                        if !library.history.isEmpty {
                            historyCarousel
                                #if os(tvOS)
                                .focusSection()
                                #endif
                        }

                        if !library.favorites.isEmpty {
                            favoritesCarousel
                                #if os(tvOS)
                                .focusSection()
                                #endif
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
        }
        .navigationTitle("精选")
        .preferredColorScheme(.dark)
        .navigationDestination(for: FeaturedNavTarget.self) { target in
            VodDetailView(site: target.site, card: target.card)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "sparkles.tv")
                .font(.system(size: 52))
                .foregroundStyle(.white.opacity(0.6))
            Text("还没有追剧或收藏记录")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
            Text("先去发现好片，观看后这里会自动展示你的追剧大海报与续播进度。")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button {
                onOpenDiscover()
            } label: {
                Label("去「找剧」发现好片", systemImage: "slider.horizontal.3")
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 4)
        }
        .padding(32)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20))
        .padding()
    }

    private func heroCard(_ item: WatchHistoryItem) -> some View {
        let heroHeight: CGFloat = {
            #if os(tvOS)
            return 420
            #else
            return 250
            #endif
        }()
        return ZStack(alignment: .leading) {
            Color.white.opacity(0.05)

            HStack(spacing: 0) {
                Spacer(minLength: 0)
                RemotePosterImage(urlString: item.card.vodPic)
                    #if os(tvOS)
                    .frame(maxWidth: 820, maxHeight: heroHeight)
                    #else
                    .frame(maxWidth: 320, maxHeight: heroHeight)
                    #endif
                    .clipped()
                    .opacity(0.78)
                    .overlay {
                        LinearGradient(
                            colors: [baseDark, baseDark.opacity(0.55), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    }
                    .overlay {
                        LinearGradient(
                            colors: [.clear, baseDark.opacity(0.25), baseDark.opacity(0.85)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text(item.durationSeconds > 0 ? "追剧中" : "继续观看")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.yellow, in: Capsule())

                    if let pct = progressPercentText(item) {
                        Text(pct)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }

                Text(item.card.vodName)
                    #if os(tvOS)
                    .font(.system(size: 46, weight: .bold))
                    #else
                    .font(.title.bold())
                    #endif
                    .foregroundStyle(.white)
                    .lineLimit(2)

                Text("上次观看到 \(item.lastEpisodeName) · 来源：\(item.site.name)")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.8))

                NavigationLink(value: FeaturedNavTarget(site: item.site, card: item.card)) {
                    Label("继续播放 \(item.lastEpisodeName)", systemImage: "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 4)
            }
            #if os(tvOS)
            .padding(40)
            .frame(maxWidth: 780, alignment: .leading)
            #else
            .padding(20)
            .frame(maxWidth: 420, alignment: .leading)
            #endif
        }
        .frame(maxWidth: .infinity, minHeight: heroHeight, maxHeight: heroHeight)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .stroke(.white.opacity(0.12), lineWidth: 1)
        }
    }

    private var historyCarousel: some View {
        let cardWidth: CGFloat = {
            #if os(tvOS)
            return 240
            #else
            return 150
            #endif
        }()
        let spacing: CGFloat = {
            #if os(tvOS)
            return 24
            #else
            return 14
            #endif
        }()

        return VStack(alignment: .leading, spacing: 14) {
            Button {
                onOpenHistory()
            } label: {
                HStack(spacing: 6) {
                    Text("我的追剧")
                        .font(.title3.bold())
                    Image(systemName: "chevron.right")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(Array(library.history.prefix(12))) { item in
                        NavigationLink(value: FeaturedNavTarget(site: item.site, card: item.card)) {
                            VodPosterCardView(
                                title: item.card.vodName,
                                imageURL: item.card.vodPic,
                                topLeftBadge: item.site.name,
                                bottomRightBadge: "看到 \(item.lastEpisodeName)",
                                subtitle: progressSubtitle(item)
                            )
                            .frame(width: cardWidth)
                        }
                        #if os(tvOS)
                        .buttonStyle(.card)
                        #else
                        .buttonStyle(.plain)
                        #endif
                    }

                    Button {
                        onOpenHistory()
                    } label: {
                        VStack(spacing: 10) {
                            Image(systemName: "chevron.right.circle.fill")
                                .font(.title)
                                .foregroundStyle(.white.opacity(0.8))
                            Text("查看全部")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                        }
                        .frame(width: cardWidth, height: cardWidth * 1.5)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(.white.opacity(0.12), lineWidth: 1)
                        }
                    }
                    #if os(tvOS)
                    .buttonStyle(.card)
                    #else
                    .buttonStyle(.plain)
                    #endif
                }
                .padding(.vertical, 6)
            }
        }
    }

    private var favoritesCarousel: some View {
        let cardWidth: CGFloat = {
            #if os(tvOS)
            return 240
            #else
            return 150
            #endif
        }()
        let spacing: CGFloat = {
            #if os(tvOS)
            return 24
            #else
            return 14
            #endif
        }()

        return VStack(alignment: .leading, spacing: 14) {
            Button {
                onOpenFavorites()
            } label: {
                HStack(spacing: 6) {
                    Text("我的收藏")
                        .font(.title3.bold())
                    Image(systemName: "chevron.right")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(Array(library.favorites.prefix(12))) { item in
                        NavigationLink(value: FeaturedNavTarget(site: item.site, card: item.card)) {
                            VodPosterCardView(
                                title: item.card.vodName,
                                imageURL: item.card.vodPic,
                                topLeftBadge: item.site.name,
                                bottomRightBadge: item.card.vodRemarks.isEmpty ? nil : item.card.vodRemarks,
                                subtitle: item.card.vodPubdate.isEmpty ? nil : item.card.vodPubdate
                            )
                            .frame(width: cardWidth)
                        }
                        #if os(tvOS)
                        .buttonStyle(.card)
                        #else
                        .buttonStyle(.plain)
                        #endif
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    private func progressPercentText(_ item: WatchHistoryItem) -> String? {
        guard item.durationSeconds > 1 else { return nil }
        let pct = min(100, max(0, Int((item.positionSeconds / item.durationSeconds) * 100)))
        return "已看 \(pct)%"
    }

    private func progressSubtitle(_ item: WatchHistoryItem) -> String {
        if let pct = progressPercentText(item) {
            return "追剧 · \(pct)"
        }
        return item.site.name
    }
}
