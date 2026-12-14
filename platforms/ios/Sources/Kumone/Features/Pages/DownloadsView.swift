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

struct DownloadsView: View {
    @ObservedObject private var downloads = DownloadManager.shared
    @State private var pendingBatch: DownloadManager.Batch?

    var body: some View {
        let saved = downloads.savedKeys
        let active = Set(downloads.activeDownloads.keys)
        let failed = Set(downloads.failedDownloads.keys)
        return List {
            if downloads.records.isEmpty, active.isEmpty, failed.isEmpty, downloads.batches.isEmpty {
                ContentUnavailableView("尚无下载", systemImage: "arrow.down.circle",
                                       description: Text("从歌曲的更多操作菜单下载音乐，即可离线播放。"))
                    .listRowSeparator(.hidden)
            }

            if !downloads.batches.isEmpty || !downloads.singleRecords.isEmpty {
                Section("播放列表") {
                    if !downloads.singleRecords.isEmpty {
                        NavigationLink {
                            DownloadedTrackList(batchID: nil)
                        } label: {
                            Label("已下载的单曲列表", systemImage: "music.note.list")
                                .font(.headline)
                        }
                    }
                    ForEach(downloads.batches) { batch in
                        let progress = batch.progress(saved: saved, active: active, failed: failed)
                        NavigationLink {
                            DownloadedTrackList(batchID: batch.id)
                        } label: {
                            HStack(spacing: 12) {
                                CachedAsyncImage(url: batch.coverURL?.resizedImageURL(192), preservesArtwork: true)
                                    .frame(width: 48, height: 48)
                                    .clipShape(.rect(cornerRadius: Theme.Radius.small))
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(batch.title).font(.headline)
                                    if progress.completed == batch.trackKeys.count {
                                        Text("\(progress.completed) 首可离线播放")
                                            .font(.subheadline).foregroundStyle(.secondary)
                                    } else {
                                        ProgressView(value: Double(progress.completed), total: Double(batch.trackKeys.count)) {
                                            Text("已下载 \(progress.completed) / \(batch.trackKeys.count) 首")
                                        }
                                        Text("待完成 \(progress.active) · 失败 \(progress.failed) · 未完成 \(progress.incomplete)")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .accessibilityIdentifier("downloadBatch-\(batch.id)")
                        .swipeActions(allowsFullSwipe: false) {
                            Button("移除下载", systemImage: "trash", role: .destructive) { pendingBatch = batch }
                            if progress.failed + progress.incomplete > 0 {
                                Button("补全缺失歌曲", systemImage: "arrow.down.circle") { downloads.complete(batch) }
                                    .tint(Theme.accent)
                            }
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
                                if item.isQueued {
                                    Text("等待下载").font(.caption).foregroundStyle(.secondary)
                                } else {
                                    TransferIndicator(progress: item.progress)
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
                    Button("全部重试", systemImage: "arrow.clockwise") { downloads.retryAll() }
                    ForEach(downloads.failedDownloads.values.sorted { $0.id < $1.id }) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.track.name)
                                Text(item.message).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("重试") { downloads.retry(item) }
                                .buttonStyle(.borderless)
                        }
                        .swipeActions {
                            Button("移除", role: .destructive) { downloads.dismissFailure(item) }
                        }
                    }
                }
            }

            PlayerClearanceSpacer().listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .navigationTitle("已下载")
        .batchRemovalDialog($pendingBatch)
    }
}

private extension View {
    func batchRemovalDialog(_ selection: Binding<DownloadManager.Batch?>, onRemoved: @escaping () -> Void = {}) -> some View {
        confirmationDialog("移除歌单下载？", isPresented: Binding(
            get: { selection.wrappedValue != nil },
            set: { if !$0 { selection.wrappedValue = nil } }
        ), titleVisibility: .visible, presenting: selection.wrappedValue) { batch in
            Button("确认移除", role: .destructive) {
                if DownloadManager.shared.deleteBatch(id: batch.id) { onRemoved() }
            }
            Button("取消", role: .cancel) {}
        } message: { batch in
            Text("将移除《\(batch.title)》的离线列表、专属文件和下载任务。保留原歌单、单独下载和其他歌单共用的歌曲。")
        }
    }
}

private struct TransferIndicator: View {
    let progress: DownloadManager.TransferProgress

    var body: some View {
        if let percent = progress.percent {
            ProgressView(value: Double(percent), total: 100) {
                Text("\(percent)%").font(.caption.monospacedDigit())
            }
            .accessibilityLabel("下载进度")
        } else {
            ProgressView("正在准备或下载").font(.caption)
        }
    }
}

private struct DownloadedTrackList: View {
    let batchID: String?
    @ObservedObject private var downloads = DownloadManager.shared
    @EnvironmentObject private var player: PlayerService
    @State private var pendingRemoval: DownloadManager.Record?
    @State private var pendingBatch: DownloadManager.Batch?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let batch = downloads.batches.first { $0.id == batchID }
        let records = batch.map { downloads.records(for: $0) } ?? (batchID == nil ? downloads.singleRecords : [])
        let tracks = records.map(\.track)
        return List {
            if records.isEmpty {
                ContentUnavailableView("暂无可离线播放的歌曲", systemImage: "arrow.down.circle")
            } else {
                CollectionHeader(
                    title: batch?.title ?? "已下载的单曲列表",
                    detail: "\(tracks.count) 首可离线播放",
                    onPlay: { player.play(tracks: tracks, source: .none, shuffle: false) },
                    onShuffle: { player.playShuffled(tracks: tracks, source: .none) }
                ) {
                    CachedAsyncImage(
                        url: (batch?.coverURL ?? tracks.first?.album.picUrl)?.resizedImageURL(600),
                        preservesArtwork: true
                    )
                }
                .padding(.top, 12)
                .padding(.bottom, 16)
                .listRowInsets(.init())
                .listRowSeparator(.hidden)
                ForEach(Array(records.enumerated()), id: \.element.id) { index, record in
                    TrackRow(track: record.track, index: index + 1, showsSeparator: index < records.count - 1) {
                        player.play(tracks: tracks, source: .none, startAt: record.track)
                    }
                    .listRowInsets(TrackRow.playlistInsets)
                    .listRowSeparator(.hidden)
                    .swipeActions(allowsFullSwipe: false) {
                        Button("移除下载", systemImage: "trash", role: .destructive) { pendingRemoval = record }
                    }
                }
            }
            PlayerClearanceSpacer().listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .listRowSpacing(0)
        .navigationTitle(batch?.title ?? "已下载的单曲列表")
        .toolbar {
            if let batch, !batch.keys.isSubset(of: downloads.savedKeys) {
                Button("继续下载", systemImage: "arrow.down.circle") { downloads.complete(batch) }
            }
            if let batch {
                Button("移除歌单下载", systemImage: "trash") { pendingBatch = batch }
                    .accessibilityIdentifier("removeDownloadedPlaylist")
            }
        }
        .batchRemovalDialog($pendingBatch) { dismiss() }
        .confirmationDialog("移除此歌曲的下载？", isPresented: Binding(
            get: { pendingRemoval != nil },
            set: { if !$0 { pendingRemoval = nil } }
        ), presenting: pendingRemoval) { record in
            Button("移除下载", role: .destructive) { downloads.delete(record) }
        } message: { _ in
            Text("这首歌会从所有离线列表中移除。")
        }
    }
}
#endif
