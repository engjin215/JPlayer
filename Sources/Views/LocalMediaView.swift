import SwiftUI
import UniformTypeIdentifiers

struct LocalMediaEntry: Identifiable, Hashable {
    var id: String { urlString }
    let name: String
    let urlString: String
}

struct LocalMediaView: View {
    @AppStorage("jplayer_lan_server_url_v1") private var serverURL = "http://192.168.0.121:8765"
    @State private var directURL = ""
    @State private var entries: [LocalMediaEntry] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var activePlayback: PlaybackRequest?
    @State private var showFileImporter = false

    private let videoExtensions = Set(["mp4", "mov", "m4v", "m3u8"])

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                #if !os(tvOS)
                VStack(alignment: .leading, spacing: 10) {
                    Label("选择本机影片文件", systemImage: "folder")
                        .font(.headline)
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("从「文件」选择影片 (.mp4 / .mov / .m4v)", systemImage: "plus.circle.fill")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding()
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                #endif

                VStack(alignment: .leading, spacing: 12) {
                    Label("Mac 局域网共享影片", systemImage: "desktopcomputer")
                        .font(.headline)

                    HStack(spacing: 12) {
                        TextField("http://192.168.0.121:8765", text: $serverURL)
                            #if !os(tvOS)
                            .textFieldStyle(.roundedBorder)
                            #endif
                            .autocorrectionDisabled()
                            #if os(iOS) || os(tvOS)
                            .textInputAutocapitalization(.never)
                            #endif

                        Button("连接并刷新") {
                            Task { await loadDirectory() }
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    if isLoading {
                        ProgressView("正在读取共享目录...")
                            .padding(.vertical, 8)
                    } else if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    } else if entries.isEmpty {
                        Text("点击「连接并刷新」即可列出电脑共享文件夹里的 MP4 / MOV 影片。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(spacing: 12) {
                            ForEach(entries) { item in
                                Button {
                                    playRemote(name: item.name, urlString: item.urlString)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "play.circle.fill")
                                            .font(.title2)
                                            .foregroundStyle(.blue)
                                        Text(item.name)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .foregroundStyle(.secondary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 8)
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        #if os(tvOS)
                        .focusSection()
                        #endif
                    }
                }
                .padding()
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))

                VStack(alignment: .leading, spacing: 12) {
                    Label("直接输入视频链接播放", systemImage: "link")
                        .font(.headline)

                    HStack(spacing: 12) {
                        TextField("输入 http(s)://...mp4 或 .m3u8 链接", text: $directURL)
                            #if !os(tvOS)
                            .textFieldStyle(.roundedBorder)
                            #endif
                            .autocorrectionDisabled()
                            #if os(iOS) || os(tvOS)
                            .textInputAutocapitalization(.never)
                            #endif

                        Button("播放") {
                            let trimmed = directURL.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            let name = URL(string: trimmed)?.lastPathComponent ?? "网络影片"
                            playRemote(name: name, urlString: trimmed)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(directURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding()
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            }
            #if os(tvOS)
            .padding(.horizontal, 48)
            .padding(.vertical, 32)
            #else
            .padding()
            #endif
        }
        .navigationTitle("本地 / 共享影片")
        #if os(iOS) || os(tvOS)
        .fullScreenCover(item: $activePlayback) { playback in
            VideoPlayerView(request: playback)
        }
        #else
        .sheet(item: $activePlayback) { playback in
            VideoPlayerView(request: playback)
        }
        #endif
        #if !os(tvOS)
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie, .video],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let didStart = url.startAccessingSecurityScopedResource()
                let title = url.deletingPathExtension().lastPathComponent
                let playURL: URL
                if didStart {
                    let tempCopy = FileManager.default.temporaryDirectory.appendingPathComponent(url.lastPathComponent)
                    try? FileManager.default.removeItem(at: tempCopy)
                    if (try? FileManager.default.copyItem(at: url, to: tempCopy)) != nil {
                        playURL = tempCopy
                    } else {
                        playURL = url
                    }
                    url.stopAccessingSecurityScopedResource()
                } else {
                    playURL = url
                }
                playRemote(name: title, urlString: playURL.absoluteString)
            case .failure(let error):
                errorMessage = "打开文件失败：\(error.localizedDescription)"
            }
        }
        #endif
        .task {
            if entries.isEmpty {
                await loadDirectory()
            }
        }
    }

    private func playRemote(name: String, urlString: String) {
        activePlayback = PlaybackRequest(
            title: name,
            episodeName: "本地/共享",
            playInfo: PlayInfo(urls: [urlString], labels: ["原画直连"]),
            initialPositionSeconds: 0,
            skipIntroSeconds: 0,
            skipOutroSeconds: 0,
            autoPlayNext: false
        )
    }

    private func loadDirectory() async {
        var raw = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        if !raw.hasPrefix("http://") && !raw.hasPrefix("https://") {
            raw = "http://" + raw
        }
        if !raw.hasSuffix("/") {
            raw += "/"
        }
        guard let baseURL = URL(string: raw) else {
            errorMessage = "共享地址格式无效"
            return
        }

        isLoading = true
        errorMessage = nil
        do {
            var request = URLRequest(url: baseURL)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 8
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                errorMessage = "连接失败（HTTP \(http.statusCode)）"
                isLoading = false
                return
            }

            // First support JSON listing from our custom lan_server.py (/list.json or HTML fallback)
            if let html = String(data: data, encoding: .utf8) {
                let parsed = parseHTMLLinks(html: html, baseURL: baseURL)
                entries = parsed
                if parsed.isEmpty {
                    errorMessage = "已连接服务器，但目录里没有找到 .mp4 / .mov / .m4v / .m3u8 文件"
                }
            }
        } catch {
            errorMessage = "无法连接共享服务：\(error.localizedDescription)\n请确保 Mac 上的共享服务正在运行，且与 Apple TV 在同一 Wi-Fi。"
        }
        isLoading = false
    }

    private func parseHTMLLinks(html: String, baseURL: URL) -> [LocalMediaEntry] {
        guard let regex = try? NSRegularExpression(pattern: #"href="([^"]+)""#, options: [.caseInsensitive]) else {
            return []
        }
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        var results: [LocalMediaEntry] = []
        var seen = Set<String>()

        for match in regex.matches(in: html, range: range) {
            guard match.numberOfRanges >= 2,
                  let hrefRange = Range(match.range(at: 1), in: html) else { continue }
            let href = String(html[hrefRange])
            if href.hasPrefix("?") || href.hasPrefix("#") || href.hasSuffix("/") { continue }
            guard let fullURL = URL(string: href, relativeTo: baseURL)?.absoluteURL else { continue }
            let ext = fullURL.pathExtension.lowercased()
            guard videoExtensions.contains(ext) else { continue }
            let decodedName = fullURL.lastPathComponent.removingPercentEncoding ?? fullURL.lastPathComponent
            let urlStr = fullURL.absoluteString
            if seen.insert(urlStr).inserted {
                results.append(LocalMediaEntry(name: decodedName, urlString: urlStr))
            }
        }
        return results.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
