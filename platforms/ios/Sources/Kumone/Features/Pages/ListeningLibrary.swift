#if os(iOS)
import SwiftUI

/// The counter survives eviction of older entries from the bounded, playable chart.
struct ListenLedger: Codable {
    private(set) var year = 0
    private(set) var total = 0
    private(set) var first: Date?
    private(set) var counts: [String: Int] = [:]
    private(set) var tracks: [Track] = []

    mutating func record(_ track: Track, on date: Date) {
        let current = Calendar.current.component(.year, from: date)
        if year != current {
            self = ListenLedger()
            year = current
            first = date
        }
        total += 1
        counts[track.playbackKey, default: 0] += 1
        tracks.removeAll { $0.playbackKey == track.playbackKey }
        tracks.insert(track, at: 0)
        if tracks.count > 300 {
            counts.removeValue(forKey: tracks.removeLast().playbackKey)
        }
    }

    var frequent: [Track] {
        tracks.sorted { counts[$0.playbackKey, default: 0] > counts[$1.playbackKey, default: 0] }
    }
}

struct ListeningLibrary: View {
    @EnvironmentObject private var player: PlayerService
    @ObservedObject private var library = LocalPlaylistStore.shared
    @State private var list = 0

    private var songs: [Track] {
        let ledger = library.listens
        switch list {
        case 1: return ledger.tracks.filter { ledger.counts[$0.playbackKey, default: 0] > 1 }
        case 2: return library.favoriteTracks.filter { ledger.counts[$0.playbackKey] == nil }
        default: return ledger.frequent
        }
    }

    var body: some View {
        let ledger = library.listens
        let tracks = songs
        List {
            if let date = ledger.first {
                Section {
                    Text("\(String(ledger.year)) 年 · 有效收听 \(ledger.total) 次").font(.title2.bold())
                    Text("自 \(date.formatted(date: .numeric, time: .omitted)) 起在本机统计，榜单按最近 300 首不同歌曲计算。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Picker("智能歌单", selection: $list) {
                Text("常听排行").tag(0)
                Text("反复听").tag(1)
                Text("重温收藏").tag(2)
            }.pickerStyle(.segmented)
            if tracks.isEmpty {
                ContentUnavailableView("暂无歌曲", systemImage: "music.note",
                                       description: Text("收藏或完整听几首歌后再来看看。"))
            } else {
                Button("播放全部", systemImage: "play.fill") { player.play(tracks: tracks, source: .none, shuffle: false) }
                ForEach(tracks, id: \.playbackKey) { song in
                    Button { player.play(tracks: tracks, source: .none, startAt: song) } label: {
                        HStack {
                            CachedAsyncImage(url: song.album.picUrl?.resizedImageURL(120))
                                .frame(width: 46, height: 46).clipShape(.rect(cornerRadius: Theme.Radius.small))
                            VStack(alignment: .leading) {
                                Text(song.name).lineLimit(1)
                                Text(song.artistNames).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if let count = ledger.counts[song.playbackKey] {
                                Text("\(count) 次").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }.buttonStyle(.plain)
                }
            }
        }.navigationTitle("听歌足迹")
    }
}

struct RoamingCovers: View {
    let tracks: [Track]
    let play: (Track) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            GeometryReader { frame in
                let size = max(100, min(frame.size.width - 52, frame.size.height * 0.58, 500))
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(tracks, id: \.playbackKey) { song in
                            VStack(spacing: 16) {
                                CachedAsyncImage(url: song.album.picUrl?.resizedImageURL(900))
                                    .aspectRatio(1, contentMode: .fill)
                                    .frame(width: size, height: size)
                                    .clipShape(.rect(cornerRadius: PlayerCorners.artwork(size)))
                                    .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
                                Text(song.name).font(.title2.bold()).lineLimit(2)
                                Text(song.artistNames).foregroundStyle(.secondary).lineLimit(1)
                                Button("从这里漫游", systemImage: "play.fill") { play(song) }
                                    .buttonStyle(.borderedProminent).controlSize(.large)
                            }
                            .multilineTextAlignment(.center)
                            .frame(width: frame.size.width, height: frame.size.height)
                            .scrollTransition { view, phase in
                                view.scaleEffect(reduced || phase.isIdentity ? 1 : 0.86)
                                    .rotation3DEffect(.degrees(reduced ? 0 : phase.value * 24), axis: (x: 1, y: 0, z: 0))
                            }
                        }
                    }.scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollIndicators(.hidden)
            }
            .navigationTitle("唱片漫游")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }
    }
}
#endif
