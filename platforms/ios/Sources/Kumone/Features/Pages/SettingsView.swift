import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsManager
#if os(iOS)
    @StateObject private var lxStore = LXSourceStore.shared
    @AppStorage("imusic.localTransition") private var localTransition = LocalTransition.off
    @AppStorage("imusic.pureAudio") private var pureAudio = false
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
    var body: some View {
        Form {
#if os(iOS)
            Section("账号与服务") {
                NavigationLink {
                    AccountSyncView()
                } label: {
                    Label("账号同步", systemImage: "person.crop.circle.badge.checkmark")
                }
                sourceManagerRow
            }
#endif
            Section("音频") {
                Picker("音频质量", selection: $settings.audioQuality) {
                    ForEach(AudioQuality.allCases) { quality in
                        Text(quality.displayName).tag(quality)
                    }
                }
#if os(iOS)
                Picker("下载歌曲衔接", selection: $localTransition) {
                    ForEach(LocalTransition.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
                }
                .disabled(pureAudio)
                NavigationLink {
                    Form {
                        Section {
                            Toggle("纯净播放", isOn: $pureAudio)
                        } footer: {
                            Text("从下一首起停用均衡器、频谱处理和歌曲衔接。")
                        }
                        Section {
                            equalizerButton.disabled(pureAudio)
                        }
                    }
                    .navigationTitle("音效")
                } label: {
                    LabeledContent("音效", value: pureAudio ? "纯净播放" : (equalizer.isEnabled ? "均衡器" : "关闭"))
                }
#else
                equalizerButton
                Picker("主题", selection: $settings.appearance) {
                    ForEach(AppAppearance.allCases) { appearance in
                        Text(appearance.displayName).tag(appearance)
                    }
                }
#endif
            }

            Section("歌词") {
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

            Section("存储") {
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
                Text("备份包含私人音源脚本与地址，请妥善保管。登录凭据与音频仅保存在本机。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
#endif
            }

            Section("关于") {
                LabeledContent("iMusic", value: appVersion)
#if os(iOS)
                Button {
                    IOSUpdater.shared.check(interactive: true)
                } label: {
                    Label("检查更新", systemImage: "arrow.triangle.2.circlepath")
                }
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
                Button {
                    updateLog.present()
                } label: {
                    Label("查看更新日志", systemImage: "doc.text.magnifyingglass")
                }
#endif
            }
        }
        .formStyle(.grouped)
#if os(iOS)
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
                Label("音源管理", systemImage: "waveform.badge.plus")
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

    private var equalizerButton: some View {
        Button {
            showEqualizer = true
        } label: {
            Label("均衡器", systemImage: "waveform.path.ecg")
        }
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

