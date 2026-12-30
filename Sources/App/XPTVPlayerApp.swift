import SwiftUI
#if os(iOS) || os(tvOS)
import AVFoundation
#endif

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case dark
    case light

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .dark: return "深色模式"
        case .light: return "浅色模式"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }
}

@main
struct XPTVPlayerApp: App {
    @AppStorage("xptv_appearance_mode_v1") private var appearanceRaw = AppearanceMode.system.rawValue

    init() {
        #if os(iOS) || os(tvOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
    }

    var body: some Scene {
        let mode = AppearanceMode(rawValue: appearanceRaw) ?? .system
        WindowGroup {
            ContentView()
                .preferredColorScheme(mode.colorScheme)
                .task {
                    if GistSyncService.shared.isConfigured {
                        await GistSyncService.shared.syncNow()
                    }
                }
        }
    }
}
