import SwiftUI

struct SiteImportView: View {
    @Bindable var siteStore: SiteStore
    @Environment(\.dismiss) private var dismiss

    @State private var syncService = GistSyncService.shared
    @State private var tokenInput = ""
    @State private var gistIdInput = ""

    @State private var jsonInput = ""
    @State private var urlInput = ""
    @State private var replaceExisting = true
    @State private var isImporting = false
    @State private var statusMessage: String?
    @State private var isError = false

    var body: some View {
        NavigationStack {
            Form {
                Section("跨设备云同步（GitHub 免费私密 Gist）") {
                    SecureField("GitHub Token（仅需勾选 gist 权限）", text: $tokenInput)
                        #if !os(tvOS)
                        .textFieldStyle(.roundedBorder)
                        #endif

                    TextField("Gist ID（留空将自动查找或创建）", text: $gistIdInput)
                        #if !os(tvOS)
                        .textFieldStyle(.roundedBorder)
                        #endif

                    HStack(spacing: 12) {
                        Button {
                            syncService.saveCredentials(token: tokenInput, gistId: gistIdInput)
                            Task {
                                await syncService.syncNow()
                                gistIdInput = syncService.gistId
                            }
                        } label: {
                            if syncService.isSyncing {
                                ProgressView()
                            } else {
                                Text("保存并立即同步")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || syncService.isSyncing)

                        if syncService.isConfigured {
                            Button("清除同步配置", role: .destructive) {
                                syncService.clearCredentials()
                                tokenInput = ""
                                gistIdInput = ""
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    if let msg = syncService.statusMessage {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(.green)
                    } else if let err = syncService.lastError {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    if let lastDate = syncService.lastSyncDate {
                        Text("上次同步：\(lastDate.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("从链接导入") {
                    HStack {
                        TextField("https://.../sites.json", text: $urlInput)
                            #if !os(tvOS)
                            .textFieldStyle(.roundedBorder)
                            #endif
                        Button("拉取") {
                            Task { await importFromURL() }
                        }
                        .disabled(urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isImporting)
                    }
                }

                Section("粘贴 JSON 配置") {
                    #if os(tvOS)
                    TextField("粘贴 JSON 配置...", text: $jsonInput)
                    #else
                    TextEditor(text: $jsonInput)
                        .font(.system(.caption, design: .monospaced))
                        .frame(minHeight: 160)
                    #endif

                    Toggle("替换现有站点列表", isOn: $replaceExisting)

                    HStack {
                        Button("导入 JSON") {
                            importFromText()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(jsonInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Spacer()

                        Button("恢复默认站点列表", role: .destructive) {
                            siteStore.resetToDefault()
                            statusMessage = "已恢复默认站点配置"
                            isError = false
                        }
                    }
                }

                if let statusMessage {
                    Section {
                        Text(statusMessage)
                            .foregroundStyle(isError ? .red : .green)
                    }
                }

                Section("站点可用性检测与清理") {
                    HStack(spacing: 12) {
                        Button {
                            Task { await siteStore.checkAllSitesHealth() }
                        } label: {
                            if siteStore.isCheckingHealth {
                                HStack(spacing: 6) {
                                    ProgressView()
                                    Text("测速中...")
                                }
                            } else {
                                Label("一键测速", systemImage: "speedometer")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(siteStore.isCheckingHealth)

                        Button("清理失效源", role: .destructive) {
                            let count = siteStore.moveFailedSitesToTrash()
                            statusMessage = count > 0 ? "已将 \(count) 个不可用站点移入回收站" : "暂无需要清理的失效站点（请先测速）"
                            isError = false
                        }
                        .buttonStyle(.bordered)
                        .disabled(siteStore.isCheckingHealth)
                    }
                }

                Section("当前已配置站点 (\(siteStore.sites.count))") {
                    ForEach(siteStore.sites) { site in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(site.name)
                                    .font(.headline)
                                Text(site.ext.isEmpty ? site.api : site.ext)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            healthBadge(for: site)
                            Button(role: .destructive) {
                                siteStore.removeSite(site)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }

                if !siteStore.deletedSites.isEmpty {
                    Section("已删除站点（回收站 · \(siteStore.deletedSites.count)）") {
                        Button("全部恢复") {
                            siteStore.restoreAllDeletedSites()
                            statusMessage = "已恢复全部已删除站点"
                            isError = false
                        }
                        .buttonStyle(.bordered)

                        ForEach(siteStore.deletedSites) { site in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(site.name)
                                        .font(.headline)
                                    Text(site.ext.isEmpty ? site.api : site.ext)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Button("恢复") {
                                    siteStore.restoreSite(site)
                                }
                                .buttonStyle(.bordered)

                                Button(role: .destructive) {
                                    siteStore.permanentlyDeleteSite(site)
                                } label: {
                                    Image(systemName: "xmark.circle")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("站点源管理")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
            .onAppear {
                tokenInput = syncService.token
                gistIdInput = syncService.gistId
            }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 520)
        #endif
    }

    @ViewBuilder
    private func healthBadge(for site: SiteItem) -> some View {
        switch siteStore.healthMap[site.id] {
        case .testing:
            ProgressView()
                .controlSize(.small)
        case .healthy(let ms, let count):
            Text(count > 0 ? "\(ms)ms · \(count)条" : "0条")
                .font(.caption2)
                .foregroundStyle(count > 0 ? .green : .orange)
        case .failed:
            Text("失效")
                .font(.caption2)
                .foregroundStyle(.red)
        case .untested, .none:
            EmptyView()
        }
    }

    private func importFromText() {
        do {
            let count = try siteStore.importJSON(jsonInput, replaceExisting: replaceExisting)
            statusMessage = "成功导入 \(count) 个站点"
            isError = false
        } catch {
            statusMessage = "JSON 解析失败: \(error.localizedDescription)"
            isError = true
        }
    }

    private func importFromURL() async {
        isImporting = true
        do {
            let count = try await siteStore.importFromURL(urlInput, replaceExisting: replaceExisting)
            statusMessage = "成功从链接导入 \(count) 个站点"
            isError = false
        } catch {
            statusMessage = "导入失败: \(error.localizedDescription)"
            isError = true
        }
        isImporting = false
    }
}
