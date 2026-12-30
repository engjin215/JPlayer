import SwiftUI

struct HistoryListView: View {
    @State private var library = LibraryStore.shared

    var body: some View {
        Group {
            if library.history.isEmpty {
                ContentUnavailableView(
                    "暂无观看历史",
                    systemImage: "clock",
                    description: Text("播放任意影片后，会自动记录剧集与播放进度。")
                )
            } else {
                List {
                    ForEach(library.history) { item in
                        NavigationLink(value: item) {
                            HStack(spacing: 12) {
                                posterThumbnail(urlString: item.card.vodPic)

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.card.vodName)
                                        .font(.headline)
                                        .lineLimit(1)
                                    Text("看到：\(item.lastEpisodeName) · \(formatTime(item.positionSeconds))")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                    Text("来源：\(item.site.name)")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 4)
                        }
                        #if !os(tvOS)
                        .swipeActions {
                            Button("删除", role: .destructive) {
                                library.removeHistory(item)
                            }
                        }
                        #else
                        .contextMenu {
                            Button("删除", role: .destructive) {
                                library.removeHistory(item)
                            }
                        }
                        #endif
                    }
                }
            }
        }
        .navigationTitle("观看历史")
        .toolbar {
            if !library.history.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button("清空", role: .destructive) {
                        library.clearHistory()
                    }
                }
            }
        }
        .navigationDestination(for: WatchHistoryItem.self) { item in
            VodDetailView(site: item.site, card: item.card)
        }
    }
}

struct FavoritesListView: View {
    @State private var library = LibraryStore.shared

    private let columns = VodPosterCardView.gridColumns

    var body: some View {
        Group {
            if library.favorites.isEmpty {
                ContentUnavailableView(
                    "暂无收藏",
                    systemImage: "heart",
                    description: Text("在影片详情页点击「收藏」，即可在此快速找到。")
                )
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(library.favorites) { item in
                            NavigationLink(value: item) {
                                VodPosterCardView(
                                    title: item.card.vodName,
                                    imageURL: item.card.vodPic,
                                    topLeftBadge: item.site.name,
                                    topLeftBadgeColor: .blue.opacity(0.85)
                                )
                            }
                            #if os(tvOS)
                            .buttonStyle(.card)
                            #else
                            .buttonStyle(.plain)
                            #endif
                            .contextMenu {
                                Button("取消收藏", role: .destructive) {
                                    library.removeFavorite(item)
                                }
                            }
                        }
                    }
                    .padding()
                }
            }
        }
        .navigationTitle("我的收藏")
        .navigationDestination(for: FavoriteItem.self) { item in
            VodDetailView(site: item.site, card: item.card)
        }
    }
}

@ViewBuilder
private func posterThumbnail(urlString: String) -> some View {
    AsyncImage(url: URL(string: urlString)) { phase in
        switch phase {
        case .success(let img):
            img.resizable().aspectRatio(contentMode: .fill)
        default:
            Image(systemName: "film")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.gray.opacity(0.15))
        }
    }
    .frame(width: 56, height: 78)
    .clipShape(RoundedRectangle(cornerRadius: 6))
}

@ViewBuilder
private func posterGridImage(urlString: String) -> some View {
    AsyncImage(url: URL(string: urlString)) { phase in
        switch phase {
        case .success(let img):
            img.resizable().aspectRatio(contentMode: .fill)
        default:
            Image(systemName: "film")
                .font(.title)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.gray.opacity(0.15))
        }
    }
    .frame(height: 210)
    .frame(maxWidth: .infinity)
    .clipped()
    .clipShape(RoundedRectangle(cornerRadius: 8))
}

private func formatTime(_ seconds: Double) -> String {
    let total = max(0, Int(seconds))
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 {
        return String(format: "%d:%02d:%02d", h, m, s)
    }
    return String(format: "%02d:%02d", m, s)
}
