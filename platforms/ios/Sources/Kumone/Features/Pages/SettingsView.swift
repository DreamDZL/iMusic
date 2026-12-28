import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsManager
#if os(iOS)
    @StateObject private var lxStore = LXSourceStore.shared
    @AppStorage("imusic.localTransition") private var localTransition = LocalTransition.off
    @AppStorage("imusic.pureAudio") private var pureAudio = false
    @AppStorage("imusic.disablePrefetch") private var disablePrefetch = false
    @AppStorage("imusic.liveActivity") private var showActivity = false
    @AppStorage("imusic.returnToPlayer") private var returnToPlayer = false
    @AppStorage("imusic.zoom") private var systemZoom = false
    @StateObject private var updateLog = IOSUpdateLogStore.shared
    @State private var isExportingBackup = false
    @State private var preparingBackup = false
    @State private var backupDocument: LibraryBackupDocument?
    @State private var backupError: String?
    @State private var exportName = "iMusic-完整备份"
#endif
    @State private var cacheSize = "计算中…"
    @State private var showEqualizer = false
    @ObservedObject private var equalizer = MoumusicEqualizer.shared
#if os(iOS)
    @State private var showSourceManager = false
#endif
    // Keep the main controls visible on first launch. Every section remains
    // collapsible, but opening the settings page with every group closed makes
    // the app look empty and hides the controls users came here to change.
    @State private var expandedSections: Set<String> = [
        "audio", "accounts", "playback", "home", "sources",
        "appearance", "lyrics",
        "storage", "updates", "about"
    ]

    var body: some View {
        Form {
            SettingsDisclosureSection("音源与音质", isExpanded: sectionBinding("audio")) {
                Text("播放优先使用已下载文件，其次使用已启用的 LX 音源。账号登录用于资料、歌单与听歌记录同步。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Picker("默认播放音质", selection: $settings.audioQuality) {
                    ForEach(AudioQuality.allCases) { quality in
                        Text("\(quality.displayName) · \(quality.sourceDisplayName)")
                            .tag(quality)
                    }
                }
#if os(iOS)
                .pickerStyle(.menu)
#endif
                #if os(iOS)
                Toggle("纯净播放", isOn: $pureAudio)
                Text("下次加载歌曲时旁路均衡器和频谱处理。系统输出格式仍由设备决定。")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("下载歌曲衔接", selection: $localTransition) {
                    ForEach(LocalTransition.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
                }
                .disabled(pureAudio)
                Text("适用于普通队列中相邻的下载歌曲。纯净播放、变速、定时关闭和插队时采用正常切歌。")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("节省流量，关闭下一首预解析", isOn: $disablePrefetch)
                #endif
                Text("播放页的音质选择仅影响当前歌曲。播放文件的实际格式以媒体检测为准。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

#if os(iOS)
            SettingsDisclosureSection("账号与同步", isExpanded: sectionBinding("accounts")) {
                NavigationLink {
                    AccountSyncView()
                } label: {
                    Label("账号同步", systemImage: "person.crop.circle.badge.checkmark")
                }
                Text("管理网易云与 QQ 音乐的登录状态和歌单同步。平台账号音源不参与播放；凭据仅保存在本机钥匙串。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
#endif

            SettingsDisclosureSection("播放设置", isExpanded: sectionBinding("playback")) {
#if os(iOS)
                Toggle("播放失败时切换平台", isOn: $settings.enableSourcePlatformFallback)
                Text(settings.enableSourcePlatformFallback
                     ? "当前平台无法播放时，允许尝试其他平台中唯一匹配的录音。"
                     : "单平台模式：只使用歌曲标记的平台，不跨平台匹配。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
#endif
                Button {
                    showEqualizer = true
                } label: {
                    HStack {
                        Label("均衡器", systemImage: "waveform.path.ecg")
                        Spacer()
                        Text(equalizer.isEnabled ? "已开启" : "已关闭")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 44)
                Text("自动切源优先尝试其他已启用音源。歌词、封面和评论跟随原曲。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("音质在歌曲播放页调整；可用档位由当前 LX 音源支持的能力决定。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            SettingsDisclosureSection("首页推荐", isExpanded: sectionBinding("home")) {
                Picker("推荐内容", selection: $settings.homeRecommendationMode) {
                    ForEach(HomeRecommendationMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                Picker("推荐平台", selection: $settings.homeRecommendationPlatform) {
                    ForEach(LXCatalogPlatform.discoveryCases) { platform in
                        Text(platform.displayName).tag(platform)
                    }
                }
                Text("聚合搜索只属于搜索页；首页始终使用你选定的一个推荐平台，并在每次刷新时重新读取内容。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

#if os(iOS)
            SettingsDisclosureSection("第三方音源", isExpanded: sectionBinding("sources")) {
                sourceManagerRow
                Text("音源管理是独立页面：可导入、更新或测试 LX 音源。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
#endif

            SettingsDisclosureSection("主题模式", isExpanded: sectionBinding("appearance")) {
                #if os(iOS)
                Toggle("系统缩放转场", isOn: $systemZoom)
                if MoumusicPlaybackActivityManager.installed {
                    Toggle("锁屏和灵动岛实时活动", isOn: $showActivity)
                        .onChange(of: showActivity) { _, enabled in
                            let manager = MoumusicPlaybackActivityManager.shared
                            let player = PlayerService.shared
                            if enabled {
                                manager.refresh(player, elapsed: player.livePlaybackTime, rate: Double(player.playbackRate))
                            } else {
                                manager.endExistingActivities()
                            }
                        }
                }
                Toggle("播放中回到前台时展开播放器", isOn: $returnToPlayer)
                Text("适用于灵动岛、锁屏及从桌面返回。快捷指令可直接打开正在播放或私人漫游。")
                    .font(.caption).foregroundStyle(.secondary)
                #endif
                AppearancePicker(selection: $settings.appearance)
                Text("Liquid Glass 的透明度与着色由 iPhone 的系统显示设置控制；iMusic 使用原生玻璃组件并跟随系统偏好。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            SettingsDisclosureSection("歌词显示", isExpanded: sectionBinding("lyrics")) {
                Toggle("显示歌词翻译", isOn: $settings.showLyricsTranslation)
                Picker("日文歌词注音", selection: $settings.lyricsAnnotation) {
                    ForEach(LyricsAnnotation.allCases) { annotation in
                        Text(annotation.displayName).tag(annotation)
                    }
                }
#if os(macOS)
                Toggle("桌面歌词", isOn: $settings.showDesktopLyrics)
                Toggle("桌面歌词水平居中", isOn: $settings.desktopLyricsCentered)
                    Text("开启后仅保留垂直位置，桌面歌词始终位于屏幕水平中心。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
#endif
            }

            SettingsDisclosureSection("存储", isExpanded: sectionBinding("storage")) {
                LabeledContent("图片缓存", value: cacheSize)
                Button("清除缓存") { clearCache() }
#if os(iOS)
                Button {
                    exportName = "iMusic-完整备份"
                    preparingBackup = true
                } label: {
                    if preparingBackup {
                        ProgressView("正在准备备份…")
                    } else {
                        Label("导出完整备份", systemImage: "square.and.arrow.up")
                    }
                }
                .disabled(preparingBackup || isExportingBackup)
                .accessibilityIdentifier("exportLibraryBackup")
                RestoreControls()
                Button {
                    do {
                        exportName = "iMusic-诊断日志"
                        backupDocument = LibraryBackupDocument(data: try PlaybackDiagnostics.export())
                        isExportingBackup = true
                    } catch { backupError = error.localizedDescription }
                } label: {
                    Label("导出诊断日志", systemImage: "waveform.path.ecg")
                }
                .disabled(preparingBackup || isExportingBackup)
                .accessibilityIdentifier("exportDiagnostics")
                Text("包含歌单、收藏、下载列表、播放和搜索记录、偏好、均衡器与同步列表。备份含 LX 脚本和音源地址，可能包含私人信息，请妥善保管。登录凭据与音频留在本机。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
#endif
            }

            SettingsDisclosureSection("更新", isExpanded: sectionBinding("updates")) {
                Toggle("启动时自动检查更新", isOn: $settings.autoCheckUpdates)
#if os(iOS)
                Button {
                    IOSUpdater.shared.check(interactive: true)
                } label: {
                    Label("检查更新", systemImage: "arrow.triangle.2.circlepath")
                }
                Button {
                    updateLog.present()
                } label: {
                    Label("查看更新日志", systemImage: "doc.text.magnifyingglass")
                }
#endif
            }

            SettingsDisclosureSection("关于", isExpanded: sectionBinding("about")) {
                LabeledContent("iMusic", value: appVersion)
                Text("播放、歌词和封面支持用户导入的 LX User API 音源。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

        }
        .formStyle(.grouped)
#if os(iOS)
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .listRowBackground(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Material.thin)
        )
        .tint(Theme.accent)
#endif
#if os(macOS)
        .frame(width: 440, height: 520)
#endif
        .task { updateCacheSize() }
        .sheet(isPresented: $showEqualizer) {
            EqualizerView()
        }
#if os(iOS)
        .task(id: preparingBackup) {
            guard preparingBackup else { return }
            defer { preparingBackup = false }
            do {
                let document = try await LibraryBackupDocument.prepare()
                try Task.checkCancellation()
                backupDocument = document
                isExportingBackup = true
            } catch {
                if !Task.isCancelled { backupError = error.localizedDescription }
            }
        }
        .onChange(of: isExportingBackup) { _, exporting in
            if !exporting { backupDocument = nil }
        }
        .fileExporter(
            isPresented: $isExportingBackup,
            document: backupDocument,
            contentType: .json,
            defaultFilename: exportName
        ) { result in
            if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled {
                backupError = error.localizedDescription
            }
        }
        .alert("导出失败", isPresented: Binding(
            get: { backupError != nil },
            set: { if !$0 { backupError = nil } }
        )) {
            Button("关闭", role: .cancel) { backupError = nil }
        } message: {
            Text(backupError ?? "")
        }
        .sheet(isPresented: $showSourceManager) {
            NavigationStack {
                LXSourceManagerView()
            }
        }
#endif
    }

    private var appVersion: String {
        ReleaseChecker.currentDisplayVersion
    }

#if os(iOS)
    private var sourceManagerRow: some View {
        Button {
            showSourceManager = true
        } label: {
            HStack {
                Label("管理 / 导入 LX 音源", systemImage: "waveform.badge.plus")
                Spacer()
                Text(lxStore.selectedSource?.name ?? "未启用")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(minHeight: 44)
    }

#endif

    private func sectionBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { expandedSections.contains(id) },
            set: { expanded in
                if expanded {
                    expandedSections.insert(id)
                } else {
                    expandedSections.remove(id)
                }
            }
        )
    }

    private func updateCacheSize() {
        Task {
            do {
                let bytes = try await ImageCache.shared.size()
                cacheSize = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            } catch { cacheSize = "无法读取" }
        }
    }

    private func clearCache() {
        Task {
            do {
                try await ImageCache.shared.clear()
                ToastCenter.shared.show("图片缓存已清除")
            } catch { ToastCenter.shared.show("部分缓存清理失败，请重试") }
            updateCacheSize()
        }
    }
}

private struct SettingsDisclosureSection<Content: View>: View {
    private let title: String
    @Binding private var isExpanded: Bool
    private let content: () -> Content

    init(
        _ title: String,
        isExpanded: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self._isExpanded = isExpanded
        self.content = content
    }

    var body: some View {
        Section {
            DisclosureGroup(isExpanded: $isExpanded) {
                content()
            } label: {
                Text(title)
                    .font(.headline.weight(.semibold))
            }
        }
    }
}

/// A compact three-way control matching the native settings pattern in the
/// reference UI. The binding applies the same transition whether the user
/// taps a segment or changes the value from an accessibility action.
private struct AppearancePicker: View {
    @Binding var selection: AppAppearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Picker("主题", selection: appearanceBinding) {
            ForEach(AppAppearance.allCases) { appearance in
                Text(appearance.displayName)
                    .tag(appearance)
            }
        }
        .pickerStyle(.segmented)
        .tint(Theme.accent)
        .animation(reduceMotion ? nil : AppAnimation.smooth, value: selection)
    }

    private var appearanceBinding: Binding<AppAppearance> {
        Binding(
            get: { selection },
            set: { newValue in
                guard newValue != selection else { return }
                if reduceMotion {
                    selection = newValue
                } else {
                    withAnimation(AppAnimation.smooth) {
                        selection = newValue
                    }
                }
            }
        )
    }
}
