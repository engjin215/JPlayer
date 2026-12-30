import SwiftUI
#if os(macOS)
import AppKit
private typealias PlatformImage = NSImage
#else
import UIKit
private typealias PlatformImage = UIImage
#endif

@MainActor
private final class PosterImageCache {
    static let shared = PosterImageCache()
    private let cache = NSCache<NSString, PlatformImage>()

    init() {
        cache.countLimit = 400
    }

    func image(for urlString: String) -> PlatformImage? {
        cache.object(forKey: urlString as NSString)
    }

    func store(_ image: PlatformImage, for urlString: String) {
        cache.setObject(image, forKey: urlString as NSString)
    }
}

struct RemotePosterImage: View {
    let urlString: String

    @State private var loadedImage: PlatformImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let loadedImage {
                #if os(macOS)
                Image(nsImage: loadedImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                #else
                Image(uiImage: loadedImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                #endif
            } else if failed {
                Image(systemName: "film")
                    .font(.title)
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .task(id: urlString) {
            await load()
        }
    }

    private func load() async {
        failed = false
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed) else {
            failed = true
            return
        }

        if let cached = PosterImageCache.shared.image(for: trimmed) {
            loadedImage = cached
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36",
            forHTTPHeaderField: "User-Agent"
        )
        if url.host?.contains("doubanio.com") == true {
            request.setValue("https://movie.douban.com/", forHTTPHeaderField: "Referer")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                failed = true
                return
            }
            guard let img = PlatformImage(data: data) else {
                failed = true
                return
            }
            PosterImageCache.shared.store(img, for: trimmed)
            loadedImage = img
        } catch {
            if !Task.isCancelled {
                failed = true
            }
        }
    }
}

/// Unified 2:3 movie/TV poster card used across all poster walls (Site browse, Global search, Rankings, Favorites).
struct VodPosterCardView: View {
    let title: String
    let imageURL: String
    var topLeftBadge: String? = nil
    var topLeftBadgeColor: Color = .blue.opacity(0.85)
    var bottomRightBadge: String? = nil
    var bottomRightIcon: String? = nil
    var bottomRightTextColor: Color = .white
    var subtitle: String? = nil

    #if os(tvOS)
    static let gridColumns = [
        GridItem(.adaptive(minimum: 240, maximum: 280), spacing: 32)
    ]
    #else
    static let gridColumns = [
        GridItem(.adaptive(minimum: 160, maximum: 205), spacing: 16)
    ]
    #endif

    var body: some View {
        let radius: CGFloat = {
            #if os(tvOS)
            return 16
            #else
            return 12
            #endif
        }()
        VStack(alignment: .leading, spacing: 8) {
            Color.white.opacity(0.06)
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay {
                    RemotePosterImage(urlString: imageURL)
                }
                .clipped()
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.25), .black.opacity(0.78)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 86)
                }
                .overlay(alignment: .topLeading) {
                    if let topLeftBadge, !topLeftBadge.isEmpty {
                        Text(topLeftBadge)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(topLeftBadgeColor, in: Capsule())
                            .padding(8)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if let bottomRightBadge, !bottomRightBadge.isEmpty {
                        Group {
                            if let bottomRightIcon {
                                Label(bottomRightBadge, systemImage: bottomRightIcon)
                            } else {
                                Text(bottomRightBadge)
                            }
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(bottomRightTextColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.62), in: Capsule())
                        .padding(8)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: radius))
                .overlay {
                    RoundedRectangle(cornerRadius: radius)
                        .stroke(.white.opacity(0.1), lineWidth: 1)
                }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    #if os(tvOS)
                    .font(.callout.weight(.semibold))
                    #else
                    .font(.subheadline.weight(.semibold))
                    #endif
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}
