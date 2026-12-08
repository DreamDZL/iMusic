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
    @EnvironmentObject private var player: PlayerService
    @State private var pendingRemoval: DownloadManager.Record?

    var body: some View {
        List {
            if downloads.records.isEmpty, downloads.activeDownloads.isEmpty, downloads.failedDownloads.isEmpty {
                ContentUnavailableView("尚无下载", systemImage: "arrow.down.circle",
                                       description: Text("从歌曲的更多操作菜单下载音乐，即可离线播放。"))
                    .listRowSeparator(.hidden)
            }

            if !downloads.activeDownloads.isEmpty {
                Section("正在下载") {
                    ForEach(downloads.activeDownloads.values.sorted { $0.id < $1.id }) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.track.name)
                                if let fraction = item.fraction {
                                    ProgressView(value: fraction)
                                        .accessibilityLabel("下载进度")
                                } else {
                                    ProgressView("正在准备下载")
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
