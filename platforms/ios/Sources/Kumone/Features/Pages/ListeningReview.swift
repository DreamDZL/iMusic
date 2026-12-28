#if os(iOS)
import SwiftUI

struct ListeningReview: View {
    @ObservedObject private var store = ListeningSyncStore.shared
    @State private var clearing = false

    var body: some View {
        let summary = store.summary
        List {
            if summary.pending.isEmpty && (summary.unmatched ?? []).isEmpty && (summary.uncertain ?? []).isEmpty {
                ContentUnavailableView("暂无需处理的记录", systemImage: "checkmark.circle")
            }
            if !summary.pending.isEmpty {
                Section("等待同步") {
                    ForEach(summary.pending) { event in
                        LabeledContent(event.track.title, value: event.inFlight ? "提交中" : "\(event.seconds) 秒")
                    }
                }
            }
            if let events = summary.unmatched, !events.isEmpty {
                Section("待确认版本 · 最近 100 条") {
                    ForEach(events) { event in
                        NavigationLink { MatchReview(event: event) } label: {
                            VStack(alignment: .leading) {
                                Text(event.track.title)
                                Text(event.track.artists.joined(separator: " / ")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if let events = summary.uncertain, !events.isEmpty {
                Section {
                    ForEach(events) { event in LabeledContent(event.track.title, value: "\(event.seconds) 秒") }
                } header: { Text("结果未确认 · 最近 50 条") }
                footer: { Text("这些记录可能已送达，已停止重试以免重复计时。") }
            }
            if let links = summary.links, !links.isEmpty {
                Button("清除已确认的版本关联（\(links.count)）", role: .destructive) { clearing = true }
                    .confirmationDialog("清除后，新记录将重新匹配", isPresented: $clearing) {
                        Button("清除关联", role: .destructive) { store.forgetLinks() }
                    }
            }
        }.navigationTitle("听歌同步明细")
    }
}

private struct MatchReview: View {
    let event: ListeningSyncEvent
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = ListeningSyncStore.shared
    @State private var candidates: [Track] = []
    @State private var loading = true
    @State private var message: String?
    @State private var selection: Track?

    var body: some View {
        List {
            Section(event.track.title) {
                Text("请选择与实际收听相同的录音。确认后会提交这次收听的 \(event.seconds) 秒，并记住本账号的对应版本。")
                    .font(.footnote)
                if loading { ProgressView() }
                if let message { Text(message).foregroundStyle(.secondary) }
                ForEach(candidates) { song in
                    Button { selection = song } label: {
                        VStack(alignment: .leading) {
                            Text(song.name)
                            Text("\(song.artistNames) · \(song.album.name) · \(song.durationMS / 1000) 秒")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("确认网易云版本")
        .task(id: event.id) { await search() }
        .refreshable { await search() }
        .onChange(of: store.summary.unmatched) { _, events in
            if !(events ?? []).contains(where: { $0.id == event.id }) { dismiss() }
        }
        .confirmationDialog("确认版本并同步？", isPresented: Binding(get: { selection != nil },
            set: { if !$0 { selection = nil } }), presenting: selection) { song in
            Button("确认《\(song.name)》 · \(song.album.name)") {
                if !store.confirm(event.id, as: song) { message = "记录已变更，请返回重试。" }
            }
        }
    }

    private func search() async {
        loading = true
        message = nil
        defer { loading = false }
        do {
            let query = ([event.track.title] + event.track.artists).joined(separator: " ")
            let reply = try await NeteaseAPI.search(query, type: .songs, limit: 30)
            guard !Task.isCancelled else { return }
            var seen = Set<Int>()
            candidates = (reply.songs ?? []).filter {
                event.track.uniqueMatch(in: [$0]) == $0.id && seen.insert($0.id).inserted
            }
            if candidates.isEmpty { message = "暂未找到歌手、版本与时长相符的录音，下拉可重试。" }
        } catch { message = "查询失败，下拉重试。" }
    }
}
#endif
