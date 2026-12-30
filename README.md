# JPlayer

**JPlayer** 是一款基于 **SwiftUI / Swift 6** 构建的原生多端影视播放器，支持 **Apple TV (`tvOS 17+`)**、**iPhone / iPad (`iOS 17+`)** 与 **Mac (`macOS 14+`)**。

> 原生流畅、无广告、支持多源聚合搜索、跨设备 GitHub Gist 云同步，以及 Apple TV 局域网扫码搜片。

---

## 核心功能

### 1. 影视源管理与多协议播放
- 支持 **XPTV JavaScript 扩展源** 与 **MacCMS 站点**，内置 `Resources/default_sites.json` 默认站点配置（共 128 个源）。
- 内置 **「看剧AI」** 本地扩展（`Resources/kanju82.js`），支持多线路自动优先级排序、播放失败自动切换下一条线路，以及播放器内手动切换 **「线路」**。
- 支持从链接或 JSON 粘贴导入自定义站点；误删站点可在删除列表中找回。

### 2. 精选追剧与发现页
- **精选（Featured）**：大海报焦点卡片与「继续播放 / 我的收藏」横向片单轮播。
- **发现（Discover Hub）**：将 **排行榜**（豆瓣热榜、高分榜等）与 **多维找剧**（类型 / 地区 / 题材 / 年份 / 排序）合并为统一页面，点击片名即可跳转全网聚合搜索。
- 每个影视源支持**最新日期 / 年份 / 地区**筛选与排序。

### 3. 全网聚合搜索与 AI 荐片
- 多源并发搜索，结果按关键词匹配度实时排序（完全匹配 → 前缀匹配 → 包含匹配 → 模糊匹配）。
- 自动联动演员 / 导演代表作查询，并在详情页展示演职人员信息。
- 内置 **AI 荐片**：支持零配置按意图解析豆瓣片库推荐片单，也支持自定义 OpenAI 兼容 API Key（`xptv_ai_api_key`）。

### 4. Apple TV (`tvOS`) 专属体验
- **现代导航与遥控器焦点优化**：tvOS 18+ 启用 `sidebarAdaptable` 侧栏；详情页采用无模糊高性能布局与 50 集分段选集矩阵，避免遥控器焦点漂移和卡顿。
- **原生全屏播放体验**：默认全屏 `AVPlayerViewController`，支持触控板左右拖拽进度条、按住确认键 2.0x 倍速快进（控制栏不遮挡）。
- **手机扫码搜片（LAN Remote Search）**：tvOS 聚合搜索页内置轻量 HTTP 服务（默认端口 `18080`），生成局域网二维码。Android、iPhone 或电脑浏览器在同一 Wi-Fi 下扫码即可推送片名或 AI 提问，并支持收藏网页和点击历史记录重复发送。

### 5. 跨设备云同步
- 支持通过 **GitHub 免费私密 Gist** 在 iPhone、iPad、Mac 与 Apple TV 之间同步：
  - 观看历史与播放进度
  - 我的收藏
  - 影视源的添加与删除记录

### 6. 本地 / 局域网共享影片
- 支持连接局域网 HTTP 文件共享服务浏览并播放 `.mp4` / `.mov` / `.m4v` / `.m3u8` 视频。
- 支持直接输入视频直链播放，以及在 iOS / macOS 端导入本地视频文件。

---

## 构建与安装

### 环境要求
- macOS + Xcode 16 或更高版本
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)（可选，仅在修改 `project.yml` 后重新生成工程时需要）
- 最低系统要求：`iOS 17.0` / `macOS 14.0` / `tvOS 17.0`

### 在 Xcode 中运行
1. 克隆仓库：
   ```bash
   git clone https://github.com/engjin215/JPlayer.git
   cd JPlayer
   open XPTVPlayer.xcodeproj
   ```
2. 在 Xcode 的 **Signing & Capabilities** 中将 **Team** 改为你自己的 Apple Developer 团队（免费 Apple ID 也可自签 7 天使用）。
3. 选择目标 Scheme 并 `Cmd + R` 安装运行：
   - `XPTVPlayer_tvOS`（Apple TV）
   - `XPTVPlayer_iOS`（iPhone / iPad）
   - `XPTVPlayer_macOS`（Mac）

### 命令行构建与测试
```bash
# 修改 project.yml 后重新生成工程
xcodegen generate

# 构建 tvOS / iOS / macOS
xcodebuild -project XPTVPlayer.xcodeproj -scheme XPTVPlayer_tvOS -destination 'generic/platform=tvOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project XPTVPlayer.xcodeproj -scheme XPTVPlayer_iOS -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project XPTVPlayer.xcodeproj -scheme XPTVPlayer_macOS -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build

# 运行 macOS 单元测试
xcodebuild -project XPTVPlayer.xcodeproj -scheme XPTVPlayer_macOS -destination 'platform=macOS' test
```

> 提示：如果在 Apple TV 上使用「手机扫码搜片」或「共享影片」，首次访问时请在系统弹窗中允许 **本地网络（Local Network）** 权限。

---

## 项目结构

```text
.
├── project.yml                         # XcodeGen 工程配置
├── Sources/
│   ├── App/                            # 应用入口 (XPTVPlayerApp)
│   ├── Models/                         # 站点与视频数据模型
│   ├── Runtime/                        # XPTV JavaScriptCore 运行时
│   ├── Services/
│   │   ├── AIMovieRecommenderService.swift
│   │   ├── DoubanMetadataService.swift
│   │   ├── GistSyncService.swift
│   │   ├── LANRemoteSearchServer.swift # Apple TV 扫码搜片局域网 HTTP 服务
│   │   ├── LibraryStore.swift
│   │   ├── MacCMSClient.swift
│   │   ├── SiteStore.swift
│   │   └── VodService.swift
│   ├── Views/
│   │   ├── ContentView.swift
│   │   ├── DiscoverFilterView.swift    # 发现页（排行榜 + 多维找剧）
│   │   ├── FeaturedHomeView.swift      # 精选追剧首页
│   │   ├── GlobalSearchView.swift      # 聚合搜索 + AI 荐片 + 扫码搜片弹窗
│   │   ├── LibraryViews.swift          # 观看历史与收藏
│   │   ├── LocalMediaView.swift        # 本地 / 局域网共享影片
│   │   ├── RankingsView.swift
│   │   ├── SiteImportView.swift        # 站点导入与 Gist 同步设置
│   │   ├── VideoPlayerView.swift       # 全屏播放器与遥控器手势
│   │   ├── VodDetailView.swift         # 详情页与分段选集
│   │   └── VodPosterCardView.swift     # 统一海报卡片组件
│   ├── Info.plist
│   └── XPTVPlayer.entitlements
├── Resources/
│   ├── Assets.xcassets/                # iOS / macOS / tvOS 应用图标与 Top Shelf
│   ├── default_sites.json              # 默认影视源配置
│   ├── kanju82.js                      # 内置看剧AI扩展
│   └── xptv_vendor.js
└── Tests/
    └── XPTVRuntimeTests.swift
```

---

## 免责声明

本项目仅用于 SwiftUI 多端开发学习与个人局域网 / 自建媒体播放研究，不提供、不存储任何受版权保护的影视资源。使用第三方站点源或网络内容时，请自行遵守当地法律法规及目标站点服务条款。
