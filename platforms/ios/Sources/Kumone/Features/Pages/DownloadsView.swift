#if os(iOS)
import SwiftUI

struct TrackDownloadAction: View {
    let track: Track

    var body: some View {
        Button {
            DownloadManager.shared.download(track)
        } label: {
            Label("下载歌曲", systemImage: "arrow.down.circle")
        }
    }
}

struct PlaylistDownloadAction: View {
    let title: String
    let tracks: [Track]
    var isComplete = true

    var body: some View {
        Button {
            DownloadManager.shared.downloadBatch(tracks, title: title)
        } label: {
            Label(isComplete ? "下载整个歌单" : "下载已加载歌曲", systemImage: "arrow.down.circle")
        }
        .disabled(tracks.isEmpty)
        .accessibilityIdentifier("downloadPlaylist")
    }
}

struct DownloadsView: View {
    @ObservedObject private var downloads = DownloadManager.shared
    @EnvironmentObject private var player: PlayerService
    @State private var pendingRemoval: DownloadManager.Record?

    var body: some View {
        let saved = Set(downloads.records.map(\.id))
        let active = Set(downloads.activeDownloads.keys)
        let failed = Set(downloads.failedDownloads.keys)
        return List {
            if downloads.records.isEmpty, active.isEmpty, failed.isEmpty, downloads.batches.isEmpty {
                ContentUnavailableView("尚无下载", systemImage: "arrow.down.circle",
                                       description: Text("从歌曲的更多操作菜单下载音乐，即可离线播放。"))
                    .listRowSeparator(.hidden)
            }

            if !downloads.batches.isEmpty {
                Section("歌单进度") {
                    ForEach(downloads.batches) { batch in
                        let progress = batch.progress(saved: saved, active: active, failed: failed)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(batch.title).font(.headline)
                            ProgressView(value: Double(progress.completed), total: Double(batch.keys.count)) {
                                Text("已下载 \(progress.completed) / \(batch.keys.count) 首")
                            }
                            if progress.active > 0 || progress.failed > 0 || progress.incomplete > 0 {
                                Text("待完成 \(progress.active) · 失败 \(progress.failed) · 未完成 \(progress.incomplete)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions(allowsFullSwipe: false) {
                            Button("隐藏进度") { downloads.dismissBatch(batch) }
                        }
                    }
                }
            }

            if !active.isEmpty {
                Section("下载队列") {
                    ForEach(downloads.activeDownloads.values.sorted {
                        if $0.isQueued != $1.isQueued { return !$0.isQueued }
                        return $0.id < $1.id
                    }) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.track.name)
                                if let fraction = item.fraction {
                                    ProgressView(value: fraction) {
                                        Text(fraction.formatted(.percent.precision(.fractionLength(0))))
                                            .font(.caption.monospacedDigit())
                                    }
                                    .accessibilityLabel("下载进度")
                                } else if item.isQueued {
                                    Text("等待下载").font(.caption).foregroundStyle(.secondary)
                                } else {
                                    ProgressView("正在准备或下载")
                                        .font(.caption)
                                }
                            }
                            Button { downloads.cancel(item) } label: {
                                Image(systemName: "xmark.circle")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("取消下载 \(item.track.name)")
                        }
                    }
                }
            }

            if !downloads.failedDownloads.isEmpty {
                Section("下载失败") {
                    ForEach(downloads.failedDownloads.values.sorted { $0.id < $1.id }) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.track.name)
                                Text(item.message).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("重试") { downloads.download(item.track, quality: item.quality) }
                                .buttonStyle(.borderless)
                        }
                        .swipeActions {
                            Button("移除", role: .destructive) { downloads.dismissFailure(item) }
                        }
                    }
                }
            }

            if !downloads.records.isEmpty {
                Section("可离线播放") {
                    ForEach(Array(downloads.records.enumerated()), id: \.element.id) { index, record in
                        TrackRow(track: record.track, index: index + 1, style: .compact) {
                            player.play(tracks: downloads.records.map(\.track), source: .none, startAt: record.track)
                        }
                        .swipeActions(allowsFullSwipe: false) {
                            Button("移除下载", systemImage: "trash", role: .destructive) { pendingRemoval = record }
                        }
                    }
                }
            }
            PlayerClearanceSpacer().listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .navigationTitle("已下载")
        .confirmationDialog("移除此歌曲的下载？", isPresented: Binding(
            get: { pendingRemoval != nil },
            set: { if !$0 { pendingRemoval = nil } }
        ), presenting: pendingRemoval) { record in
            Button("移除下载", role: .destructive) { downloads.delete(record) }
        }
    }
}
#endif
