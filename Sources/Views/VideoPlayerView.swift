import AVKit
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS) || os(tvOS)
import AVFoundation
import UIKit
#endif

struct PlaybackRequest: Identifiable {
    let id = UUID()
    let title: String
    let episodeName: String
    let playInfo: PlayInfo
    var initialPositionSeconds: Double = 0
    var skipIntroSeconds: Double = 0
    var skipOutroSeconds: Double = 0
    var autoPlayNext: Bool = true
}

enum VideoQualityPreset: String, CaseIterable, Identifiable {
    case auto = "自动"
    case uhd4k = "4K (2160P)"
    case bluray = "蓝光 (原画)"
    case fhd1080 = "1080P"
    case hd720 = "720P"
    case sd480 = "480P"

    var id: String { rawValue }

    var maxResolution: CGSize {
        switch self {
        case .auto, .bluray: return .zero
        case .uhd4k: return CGSize(width: 3840, height: 2160)
        case .fhd1080: return CGSize(width: 1920, height: 1080)
        case .hd720: return CGSize(width: 1280, height: 720)
        case .sd480: return CGSize(width: 854, height: 480)
        }
    }

    var peakBitRate: Double {
        switch self {
        case .auto, .bluray: return 0
        case .uhd4k: return 25_000_000
        case .fhd1080: return 8_000_000
        case .hd720: return 3_500_000
        case .sd480: return 1_500_000
        }
    }
}

enum AudioSpatialPreset: String, CaseIterable, Identifiable {
    case dolbyAtmos = "杜比全景声 / 空间音频"
    case stereo = "标准立体声"

    var id: String { rawValue }
}

struct VideoPlayerView: View {
    let request: PlaybackRequest
    var onPreviousEpisode: (() -> Void)?
    var onNextEpisode: (() -> Void)?
    var onProgress: ((Double, Double) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var selectedURLIndex = 0
    @State private var playbackRate: Float = 1.0
    @State private var selectedQuality: VideoQualityPreset = .auto
    @State private var selectedAudio: AudioSpatialPreset = .dolbyAtmos

    @State private var player: AVPlayer?
    @State private var timeObserver: Any?
    @State private var endObserver: NSObjectProtocol?
    @State private var statusObservation: NSKeyValueObservation?
    @State private var didAutoAdvance = false
    @State private var errorMessage: String?

    // Gesture feedback
    @State private var dragOffsetSeconds: Double?
    @State private var gestureHintText: String?
    @State private var hintTask: Task<Void, Never>?
    @State private var isLongPressBoostActive = false
    @State private var macLongPressTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let player {
                #if os(iOS) || os(tvOS)
                UIKitPlayerControllerView(
                    player: player,
                    lineLabels: request.playInfo.urls.indices.map { request.playInfo.label(for: $0) },
                    selectedLineIndex: selectedURLIndex,
                    selectedQuality: selectedQuality,
                    selectedAudio: selectedAudio,
                    onSelectLine: { idx in
                        guard idx != selectedURLIndex, idx >= 0, idx < request.playInfo.urls.count else { return }
                        showHint("已切换至：\(request.playInfo.label(for: idx))")
                        selectedURLIndex = idx
                    },
                    onSelectQuality: { preset in
                        applyQualityPreset(preset)
                    },
                    onSelectAudio: { preset in
                        applyAudioPreset(preset)
                    },
                    onLongPressChanged: { pressing in
                        setLongPressBoost(pressing)
                    },
                    onSwipeSeek: { delta in
                        seekRelative(seconds: delta)
                        showHint(delta > 0 ? "快进 \(Int(delta)) 秒" : "快退 \(Int(abs(delta))) 秒")
                    }
                )
                .ignoresSafeArea()
                #else
                VideoPlayer(player: player)
                    .ignoresSafeArea()
                    .overlay {
                        gestureLayer
                    }
                #endif
            } else if let errorMessage {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.largeTitle)
                        .foregroundStyle(.yellow)
                    Text(errorMessage)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }
            } else {
                ProgressView("正在加载视频...")
                    .tint(.white)
                    .foregroundStyle(.white)
            }

            if isLongPressBoostActive {
                VStack {
                    Label("2.0x 倍速播放中", systemImage: "forward.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(.black.opacity(0.75), in: Capsule())
                        .padding(.top, 24)
                    Spacer()
                }
            } else if let dragOffsetSeconds {
                let sign = dragOffsetSeconds >= 0 ? "+" : "-"
                Text("\(sign)\(formatSeconds(abs(dragOffsetSeconds)))")
                    .font(.title2.monospacedDigit().bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
            } else if let gestureHintText {
                Text(gestureHintText)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.75), in: Capsule())
            }

            #if !os(tvOS)
            VStack {
                HStack(spacing: 10) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(10)
                            .background(.black.opacity(0.55), in: Circle())
                    }
                    .buttonStyle(.plain)

                    Menu {
                        if request.playInfo.urls.count > 1 {
                            Section("电视源 / 线路") {
                                ForEach(request.playInfo.urls.indices, id: \.self) { idx in
                                    let label = request.playInfo.label(for: idx)
                                    Button {
                                        guard idx != selectedURLIndex else { return }
                                        showHint("已切换至：\(label)")
                                        selectedURLIndex = idx
                                    } label: {
                                        if selectedURLIndex == idx {
                                            Label(idx == 0 ? "\(label)（推荐）" : label, systemImage: "checkmark")
                                        } else {
                                            Text(idx == 0 ? "\(label)（推荐）" : label)
                                        }
                                    }
                                }
                            }
                        }
                        Section("画质") {
                            ForEach(VideoQualityPreset.allCases) { preset in
                                Button {
                                    applyQualityPreset(preset)
                                } label: {
                                    if selectedQuality == preset {
                                        Label(preset.rawValue, systemImage: "checkmark")
                                    } else {
                                        Text(preset.rawValue)
                                    }
                                }
                            }
                        }
                        Section("音频") {
                            ForEach(AudioSpatialPreset.allCases) { preset in
                                Button {
                                    applyAudioPreset(preset)
                                } label: {
                                    if selectedAudio == preset {
                                        Label(preset.rawValue, systemImage: "checkmark")
                                    } else {
                                        Text(preset.rawValue)
                                    }
                                }
                            }
                        }
                    } label: {
                        Label(selectedQuality.rawValue, systemImage: "4k.tv")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(.black.opacity(0.55), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Spacer()
                }
                .padding(.leading, 16)
                .padding(.top, 12)

                Spacer()
            }
            #endif
        }
        #if os(macOS)
        .frame(minWidth: 860, minHeight: 540)
        #endif
        .onAppear {
            loadPlayer(at: selectedURLIndex)
            #if os(macOS)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                if let win = NSApplication.shared.keyWindow, !win.styleMask.contains(.fullScreen) {
                    win.toggleFullScreen(nil)
                }
            }
            #endif
        }
        .onChange(of: selectedURLIndex) { _, newValue in
            loadPlayer(at: newValue)
        }
        .onChange(of: request.id) { _, _ in
            selectedURLIndex = 0
            loadPlayer(at: 0)
        }
        .onDisappear {
            reportCurrentProgress()
            cleanupPlayer()
        }
    }

    #if os(macOS)
    private var gestureLayer: some View {
        GeometryReader { geo in
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 24)
                        .onChanged { value in
                            let delta = Double(value.translation.width) / 6.0
                            dragOffsetSeconds = delta
                        }
                        .onEnded { value in
                            let delta = Double(value.translation.width) / 6.0
                            dragOffsetSeconds = nil
                            seekRelative(seconds: delta)
                        }
                )
                .onTapGesture(count: 2) { location in
                    let width = max(geo.size.width, 1)
                    let ratio = location.x / width
                    if ratio < 0.28 {
                        seekRelative(seconds: -15)
                        showHint("快退 15 秒")
                    } else if ratio > 0.72 {
                        seekRelative(seconds: 15)
                        showHint("快进 15 秒")
                    } else {
                        togglePlayPause()
                    }
                }
                .onLongPressGesture(minimumDuration: 0.35, pressing: { pressing in
                    if pressing {
                        macLongPressTask?.cancel()
                        macLongPressTask = Task {
                            try? await Task.sleep(for: .milliseconds(320))
                            if !Task.isCancelled {
                                setLongPressBoost(true)
                            }
                        }
                    } else {
                        macLongPressTask?.cancel()
                        setLongPressBoost(false)
                    }
                }, perform: {})
        }
        .padding(.bottom, 56)
    }
    #endif

    // MARK: - Player Lifecycle

    private func loadPlayer(at index: Int) {
        reportCurrentProgress()
        cleanupPlayer()
        errorMessage = nil

        #if os(iOS) || os(tvOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif

        guard index < request.playInfo.urls.count else {
            errorMessage = "未获取到有效播放地址"
            return
        }

        let rawURL = request.playInfo.urls[index].trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: rawURL) else {
            errorMessage = "播放地址格式无效: \(rawURL)"
            return
        }

        let headers = request.playInfo.headers(for: index)
        var assetOptions: [String: Any] = [:]
        if !headers.isEmpty {
            assetOptions["AVURLAssetHTTPHeaderFieldsKey"] = headers
        }
        let pathExt = url.pathExtension.lowercased()
        if pathExt.isEmpty {
            let lower = rawURL.lowercased()
            if lower.contains(".m3u8") || lower.contains("m3u8") {
                assetOptions["AVURLAssetOverrideMIMETypeKey"] = "application/vnd.apple.mpegurl"
            } else if lower.contains(".mp4") || lower.contains("mp4") {
                assetOptions["AVURLAssetOverrideMIMETypeKey"] = "video/mp4"
            }
        }
        let asset = assetOptions.isEmpty
            ? AVURLAsset(url: url)
            : AVURLAsset(url: url, options: assetOptions)

        let item = AVPlayerItem(asset: asset)
        applyQualityToItem(item, preset: selectedQuality)
        applyAudioToItem(item, preset: selectedAudio)

        let newPlayer = AVPlayer(playerItem: item)
        newPlayer.isMuted = false
        newPlayer.volume = 1.0
        self.player = newPlayer
        didAutoAdvance = false

        if request.initialPositionSeconds > 5 {
            let target = CMTime(seconds: request.initialPositionSeconds, preferredTimescale: 600)
            newPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
            showHint("已续播至 \(formatSeconds(request.initialPositionSeconds))")
        } else if request.skipIntroSeconds > 0 {
            let target = CMTime(seconds: request.skipIntroSeconds, preferredTimescale: 600)
            newPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
            showHint("已跳过片头 \(Int(request.skipIntroSeconds)) 秒")
        }

        newPlayer.play()
        if playbackRate != 1.0 {
            newPlayer.rate = playbackRate
        }

        statusObservation?.invalidate()
        statusObservation = item.observe(\.status, options: [.new]) { observedItem, _ in
            if observedItem.status == .failed {
                let errText = observedItem.error?.localizedDescription ?? "播放失败"
                Task { @MainActor in
                    let nextIndex = index + 1
                    if nextIndex < request.playInfo.urls.count {
                        showHint("当前线路失败，已自动切换线路 \(nextIndex + 1)/\(request.playInfo.urls.count)")
                        selectedURLIndex = nextIndex
                    } else {
                        errorMessage = "播放失败：\(errText)"
                    }
                }
            }
        }

        if request.autoPlayNext, onNextEpisode != nil {
            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { _ in
                Task { @MainActor in
                    triggerAutoNextEpisode()
                }
            }
        }

        let interval = CMTime(seconds: 2, preferredTimescale: 1)
        timeObserver = newPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { _ in
            Task { @MainActor in
                reportCurrentProgress()
                checkSkipOutro()
            }
        }
    }

    private func applyQualityPreset(_ preset: VideoQualityPreset) {
        selectedQuality = preset
        if let item = player?.currentItem {
            applyQualityToItem(item, preset: preset)
        }
        showHint("画质：\(preset.rawValue)")
    }

    private func applyAudioPreset(_ preset: AudioSpatialPreset) {
        selectedAudio = preset
        if let item = player?.currentItem {
            applyAudioToItem(item, preset: preset)
        }
        showHint("音效：\(preset.rawValue)")
    }

    private func applyQualityToItem(_ item: AVPlayerItem, preset: VideoQualityPreset) {
        item.preferredPeakBitRate = preset.peakBitRate
        item.preferredMaximumResolution = preset.maxResolution
    }

    private func applyAudioToItem(_ item: AVPlayerItem, preset: AudioSpatialPreset) {
        switch preset {
        case .dolbyAtmos:
            item.allowedAudioSpatializationFormats = .monoStereoAndMultichannel
        case .stereo:
            item.allowedAudioSpatializationFormats = []
        }
    }

    private func checkSkipOutro() {
        guard request.autoPlayNext,
              request.skipOutroSeconds > 0,
              !didAutoAdvance,
              onNextEpisode != nil,
              let player,
              let item = player.currentItem else {
            return
        }
        let current = player.currentTime().seconds
        let duration = item.duration.seconds
        guard current.isFinite, duration.isFinite,
              duration > request.skipIntroSeconds + request.skipOutroSeconds + 15 else {
            return
        }
        if duration - current <= request.skipOutroSeconds {
            triggerAutoNextEpisode()
        }
    }

    private func triggerAutoNextEpisode() {
        guard !didAutoAdvance, let onNextEpisode else { return }
        didAutoAdvance = true
        showHint("即将播放下一集")
        onNextEpisode()
    }

    private func setLongPressBoost(_ active: Bool) {
        guard isLongPressBoostActive != active else { return }
        isLongPressBoostActive = active
        guard let player else { return }
        if active {
            playbackRate = player.defaultRate > 0 ? player.defaultRate : 1.0
            if player.timeControlStatus != .playing {
                player.play()
            }
            player.defaultRate = 2.0
            player.rate = 2.0
        } else {
            let restoreRate = playbackRate > 0 ? playbackRate : 1.0
            player.defaultRate = restoreRate
            if player.timeControlStatus == .playing {
                player.rate = restoreRate
            }
        }
    }

    private func togglePlayPause() {
        guard let player else { return }
        if player.timeControlStatus == .playing {
            player.pause()
            showHint("已暂停")
        } else {
            player.play()
            player.rate = playbackRate
            showHint("继续播放")
        }
    }

    private func seekRelative(seconds delta: Double) {
        guard let player else { return }
        let current = player.currentTime().seconds
        let duration = player.currentItem?.duration.seconds ?? .infinity
        let targetSec = max(0, min(duration.isFinite ? duration : .greatestFiniteMagnitude, current + delta))
        let target = CMTime(seconds: targetSec, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func reportCurrentProgress() {
        guard let player, let item = player.currentItem else { return }
        let current = player.currentTime().seconds
        let duration = item.duration.seconds
        guard current.isFinite, current > 0 else { return }
        let validDuration = (duration.isFinite && duration > 0) ? duration : 0
        onProgress?(current, validDuration)
    }

    private func cleanupPlayer() {
        statusObservation?.invalidate()
        statusObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        if let observer = timeObserver, let player {
            player.removeTimeObserver(observer)
        }
        timeObserver = nil
        player?.pause()
        player = nil
    }

    private func showHint(_ text: String) {
        hintTask?.cancel()
        gestureHintText = text
        hintTask = Task {
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled {
                gestureHintText = nil
            }
        }
    }

    private func formatSeconds(_ seconds: Double) -> String {
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}

#if os(iOS) || os(tvOS)
private final class JPlayerAVPlayerViewController: AVPlayerViewController, UIGestureRecognizerDelegate, AVPlayerViewControllerDelegate {
    var onLongPressChanged: ((Bool) -> Void)?
    var onSwipeSeek: ((Double) -> Void)?

    #if os(tvOS)
    private var isTransportBarVisible = false
    private var tvGesturesInstalled = false
    private var tvWindowLongPress: UILongPressGestureRecognizer?
    private var tvTouchHold: UILongPressGestureRecognizer?
    private var tvSwipeLeft: UISwipeGestureRecognizer?
    private var tvSwipeRight: UISwipeGestureRecognizer?

    override func viewDidLoad() {
        super.viewDidLoad()
        self.delegate = self
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        installTVGesturesIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        removeTVGestures()
        onLongPressChanged?(false)
    }

    private func installTVGesturesIfNeeded() {
        guard !tvGesturesInstalled, let window = view.window else { return }
        tvGesturesInstalled = true

        let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleTVLongPress(_:)))
        lp.minimumPressDuration = 0.35
        lp.allowedTouchTypes = []
        lp.allowedPressTypes = [NSNumber(value: UIPress.PressType.select.rawValue)]
        lp.cancelsTouchesInView = false
        lp.delaysTouchesBegan = false
        lp.delegate = self
        window.addGestureRecognizer(lp)
        tvWindowLongPress = lp

        let touchHold = UILongPressGestureRecognizer(target: self, action: #selector(handleTVLongPress(_:)))
        touchHold.minimumPressDuration = 0.45
        touchHold.allowableMovement = 60
        touchHold.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        touchHold.allowedPressTypes = []
        touchHold.cancelsTouchesInView = false
        touchHold.delaysTouchesBegan = false
        touchHold.delegate = self
        view.addGestureRecognizer(touchHold)
        tvTouchHold = touchHold

        let left = UISwipeGestureRecognizer(target: self, action: #selector(handleTVSwipeLeft))
        left.direction = .left
        left.cancelsTouchesInView = false
        left.delegate = self
        view.addGestureRecognizer(left)
        tvSwipeLeft = left

        let right = UISwipeGestureRecognizer(target: self, action: #selector(handleTVSwipeRight))
        right.direction = .right
        right.cancelsTouchesInView = false
        right.delegate = self
        view.addGestureRecognizer(right)
        tvSwipeRight = right
    }

    private func removeTVGestures() {
        tvWindowLongPress?.view?.removeGestureRecognizer(tvWindowLongPress!)
        tvWindowLongPress = nil
        tvTouchHold?.view?.removeGestureRecognizer(tvTouchHold!)
        tvTouchHold = nil
        tvSwipeLeft?.view?.removeGestureRecognizer(tvSwipeLeft!)
        tvSwipeLeft = nil
        tvSwipeRight?.view?.removeGestureRecognizer(tvSwipeRight!)
        tvSwipeRight = nil
        tvGesturesInstalled = false
    }

    nonisolated func playerViewController(
        _ playerViewController: AVPlayerViewController,
        willTransitionToVisibilityOfTransportBar visible: Bool,
        with coordinator: any AVPlayerViewControllerAnimationCoordinator
    ) {
        Task { @MainActor in
            self.isTransportBarVisible = visible
        }
    }

    private var isFocusedOnHUDControlButton: Bool {
        guard let focused = view.window?.windowScene?.focusSystem?.focusedItem else {
            return false
        }
        if focused is UIButton {
            return true
        }
        let name = String(describing: type(of: focused))
        return name.contains("Button")
            || name.contains("Menu")
            || name.contains("Cell")
            || name.contains("Action")
            || name.contains("ControlItem")
            || name.contains("Alert")
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === tvSwipeLeft || gestureRecognizer === tvSwipeRight {
            return !isFocusedOnHUDControlButton
        }
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }

    @MainActor
    @objc private func handleTVSwipeLeft() {
        guard !isFocusedOnHUDControlButton else { return }
        onSwipeSeek?(-15)
    }

    @MainActor
    @objc private func handleTVSwipeRight() {
        guard !isFocusedOnHUDControlButton else { return }
        onSwipeSeek?(15)
    }

    @MainActor
    @objc private func handleTVLongPress(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            showsPlaybackControls = false
            onLongPressChanged?(true)
        case .ended, .cancelled, .failed:
            onLongPressChanged?(false)
            showsPlaybackControls = true
        default:
            break
        }
    }
    #endif
}

private struct UIKitPlayerControllerView: UIViewControllerRepresentable {
    let player: AVPlayer
    let lineLabels: [String]
    let selectedLineIndex: Int
    let selectedQuality: VideoQualityPreset
    let selectedAudio: AudioSpatialPreset
    let onSelectLine: (Int) -> Void
    let onSelectQuality: (VideoQualityPreset) -> Void
    let onSelectAudio: (AudioSpatialPreset) -> Void
    let onLongPressChanged: (Bool) -> Void
    let onSwipeSeek: (Double) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onLongPressChanged: onLongPressChanged)
    }

    func makeUIViewController(context: Context) -> JPlayerAVPlayerViewController {
        let controller = JPlayerAVPlayerViewController()
        controller.player = player
        controller.videoGravity = .resizeAspect
        controller.onLongPressChanged = onLongPressChanged
        controller.onSwipeSeek = onSwipeSeek
        controller.speeds = [
            AVPlaybackSpeed(rate: 0.5, localizedName: "0.5x"),
            AVPlaybackSpeed(rate: 0.75, localizedName: "0.75x"),
            AVPlaybackSpeed(rate: 1.0, localizedName: "1.0x"),
            AVPlaybackSpeed(rate: 1.25, localizedName: "1.25x"),
            AVPlaybackSpeed(rate: 1.5, localizedName: "1.5x"),
            AVPlaybackSpeed(rate: 2.0, localizedName: "2.0x"),
            AVPlaybackSpeed(rate: 3.0, localizedName: "3.0x")
        ]

        #if os(iOS)
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true

        let longPress = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleLongPress(_:))
        )
        longPress.minimumPressDuration = 0.35
        longPress.cancelsTouchesInView = false
        longPress.delegate = context.coordinator
        controller.view.addGestureRecognizer(longPress)
        #endif

        #if os(tvOS)
        controller.requiresLinearPlayback = false
        controller.isSkipForwardEnabled = true
        controller.isSkipBackwardEnabled = true
        controller.transportBarCustomMenuItems = buildTVMenuItems()
        #endif

        return controller
    }

    func updateUIViewController(_ uiViewController: JPlayerAVPlayerViewController, context: Context) {
        context.coordinator.onLongPressChanged = onLongPressChanged
        uiViewController.onLongPressChanged = onLongPressChanged
        uiViewController.onSwipeSeek = onSwipeSeek
        if uiViewController.player !== player {
            uiViewController.player = player
        }
        #if os(tvOS)
        uiViewController.transportBarCustomMenuItems = buildTVMenuItems()
        #endif
    }

    #if os(tvOS)
    private func buildTVMenuItems() -> [UIMenuElement] {
        var menus: [UIMenuElement] = []

        if lineLabels.count > 1 {
            let lineActions = lineLabels.enumerated().map { idx, label in
                UIAction(
                    title: idx == 0 ? "\(label)（推荐）" : label,
                    state: selectedLineIndex == idx ? .on : .off
                ) { _ in
                    onSelectLine(idx)
                }
            }
            let lineMenu = UIMenu(
                title: "线路",
                image: UIImage(systemName: "tv"),
                children: lineActions
            )
            menus.append(lineMenu)
        }

        let qualityActions = VideoQualityPreset.allCases.map { preset in
            UIAction(
                title: preset.rawValue,
                state: selectedQuality == preset ? .on : .off
            ) { _ in
                onSelectQuality(preset)
            }
        }
        let qualityMenu = UIMenu(
            title: "画质",
            image: UIImage(systemName: "4k.tv"),
            children: qualityActions
        )
        menus.append(qualityMenu)

        let audioActions = AudioSpatialPreset.allCases.map { preset in
            UIAction(
                title: preset.rawValue,
                state: selectedAudio == preset ? .on : .off
            ) { _ in
                onSelectAudio(preset)
            }
        }
        let audioMenu = UIMenu(
            title: "杜比全景声",
            image: UIImage(systemName: "spatial.audio.fill"),
            children: audioActions
        )
        menus.append(audioMenu)

        return menus
    }
    #endif

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onLongPressChanged: (Bool) -> Void

        init(onLongPressChanged: @escaping (Bool) -> Void) {
            self.onLongPressChanged = onLongPressChanged
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }

        @MainActor
        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            switch recognizer.state {
            case .began:
                onLongPressChanged(true)
            case .ended, .cancelled, .failed:
                onLongPressChanged(false)
            default:
                break
            }
        }
    }
}
#endif
