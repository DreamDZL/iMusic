#if os(iOS)
import Foundation

struct LibraryRestore: Sendable {
    let data: Data
    let summary: String
    static let pending = URL.applicationSupportDirectory.appendingPathComponent("pending-restore.json")
    static let resultKey = "imusic.restoreResult"
    static let limit = 128 * 1024 * 1024

    static func checkSize(_ size: Int) throws {
        guard size <= limit else { throw Failure.tooLarge }
    }

    enum Failure: LocalizedError {
        case invalid, tooLarge
        var errorDescription: String? {
            switch self {
            case .invalid: "备份格式或内容无效，请选择 iMusic 导出的完整备份。"
            case .tooLarge: "备份超过 128 MB，请精简自定义封面或音源后重试。"
            }
        }
    }

    @concurrent static func preview(_ url: URL) async throws -> LibraryRestore {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        while let chunk = try file.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            try checkSize(data.count + chunk.count)
            data.append(chunk)
        }
        try Task.checkCancellation()
        return try LibraryRestore(data: data)
    }

    init(data: Data) throws {
        let backup = try Contents(data)
        self.data = data
        summary = "\(backup.playlists.count) 个歌单、\(backup.favorites.count) 首收藏、\(backup.sources.count) 个音源。"
    }

    @concurrent func stage() async throws {
        try FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        try Task.checkCancellation()
        try data.write(to: Self.pending, options: [.atomic, .completeFileProtection])
    }

    // Run before any singleton takes its first snapshot of UserDefaults.
    static func applyPending() {
        guard FileManager.default.fileExists(atPath: pending.path) else { return }
        do {
            let backup = try Contents(Data(contentsOf: pending, options: .mappedIfSafe))
            try backup.merge(defaults: .standard, sourcesURL: LXSourceStore.fileURL)
            try FileManager.default.removeItem(at: pending)
            UserDefaults.standard.set("备份已恢复", forKey: resultKey)
        } catch {
            UserDefaults.standard.set("恢复失败，请在设置中重新选择备份。", forKey: resultKey)
            try? FileManager.default.removeItem(at: pending)
        }
    }

    struct Contents {
        private static func decodeLists(_ data: Data) throws -> [LocalPlaylist] {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            do { return try decoder.decode([LocalPlaylist].self, from: data) }
            catch {
                // Earlier restores wrote Foundation reference-date seconds.
                return try JSONDecoder().decode([LocalPlaylist].self, from: data)
            }
        }

        let playlists: [LocalPlaylist]
        let favorites: [Track]
        let recent: [Track]
        let sources: [LXSourceStore.Source]
        let sync: LXSyncListData?
        let presets: [MoumusicEqualizerCustomPreset]?
        let root: [String: Any]
        let settings: [String: Any]

        init(_ data: Data) throws {
            try LibraryRestore.checkSize(data.count)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  json["formatVersion"] as? Int == 1, json["exportedAt"] is String,
                  let preferences = json["preferences"] as? [String: Any],
                  let eq = json["equalizer"] as? [String: Any],
                  json["listeningHistory"] is [String], json["searchHistory"] is [String]
            else { throw Failure.invalid }
            root = json
            func decode<T: Decodable>(_ value: Any?, as type: T.Type) throws -> T? {
                guard let value else { return nil }
                guard JSONSerialization.isValidJSONObject(value) else { throw Failure.invalid }
                return try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: value))
            }
            var lists: [LocalPlaylist] = []
            if let value = json["playlists"] {
                guard value is [Any] else { throw Failure.invalid }
                lists = try Self.decodeLists(JSONSerialization.data(withJSONObject: value))
            }
            favorites = try decode(json["favorites"], as: [Track].self) ?? []
            recent = try decode(json["recentTracks"], as: [Track].self) ?? []
            sources = try decode(json["lxSources"], as: [LXSourceStore.Source].self) ?? []
            sync = try decode(json["lxSyncPlaylists"], as: LXSyncListData.self)
            presets = try decode(eq["customPresets"], as: [MoumusicEqualizerCustomPreset].self)
            guard Set(sources.map(\.id)).count == sources.count,
                  sources.allSatisfy({ !$0.id.isEmpty && $0.script.utf8.count <= 16_000_000 && LXSourceStore.isLXScript($0.script) }),
                  lists.allSatisfy({ abs($0.createdAt.timeIntervalSince1970) < 1e12 && abs(($0.updatedAt ?? $0.createdAt).timeIntervalSince1970) < 1e12 })
            else { throw Failure.invalid }
            var values = preferences.filter { LibraryBackup.preferences.contains($0.key) }
            for key in LibraryBackup.equalizer { values[key] = eq[key] }
            for (key, value) in values {
                if key == "moumusic.equalizer.bandGains" {
                    guard value is [Double] else { throw Failure.invalid }
                } else if !(value is String || value is NSNumber) { throw Failure.invalid }
            }
            settings = values
            // Never trust a backup's file paths or claim that audio exists locally.
            let records = try decode(json["downloadManifest"], as: [DownloadManager.Record].self) ?? []
            let groups = try decode(json["downloadCollections"], as: DownloadManager.Collections.self)
            let tracks = Dictionary(records.map { ($0.id, $0.track) }, uniquingKeysWith: { first, _ in first })
            let batches = groups?.playlists ?? []
            let grouped = Set(batches.flatMap(\.trackKeys))
            func addList(_ title: String, _ songs: [Track]) {
                guard !songs.isEmpty, !lists.contains(where: { $0.name == title }) else { return }
                lists.append(LocalPlaylist(name: title, tracks: songs))
            }
            for batch in batches { addList(batch.title, batch.trackKeys.compactMap { tracks[$0] }) }
            addList("已下载的单曲列表", records.filter { !grouped.contains($0.id) || groups?.singles.contains($0.id) == true }.map(\.track))
            playlists = lists
        }

        func merge(defaults: UserDefaults, sourcesURL: URL) throws {
            let decoder = JSONDecoder()
            let encoder = JSONEncoder()
            func existing<T: Decodable>(_ key: String, _ type: T.Type) throws -> [T] {
                guard let data = defaults.data(forKey: key) else { return [] }
                return try decoder.decode([T].self, from: data)
            }
            func union(_ current: [Track], _ incoming: [Track]) -> [Track] {
                var seen = Set(current.map(\.playbackKey))
                return current + incoming.filter { seen.insert($0.playbackKey).inserted }
            }
            var changes = settings
            let key = "moumusic.localPlaylists.v1"
            var lists = try defaults.data(forKey: key).map(Self.decodeLists) ?? []
            for list in playlists {
                if let index = lists.firstIndex(where: { $0.id == list.id }) {
                    lists[index].tracks = union(lists[index].tracks, list.tracks)
                } else if !lists.contains(where: { $0.name == list.name && $0.tracks.map(\.playbackKey) == list.tracks.map(\.playbackKey) }) {
                    lists.append(list)
                }
            }
            let playlistEncoder = JSONEncoder()
            playlistEncoder.dateEncodingStrategy = .iso8601
            changes[key] = try playlistEncoder.encode(lists)
            for (key, incoming) in [("imusic.localFavorites.v1", favorites), ("imusic.recentTracks.v1", recent)] {
                changes[key] = try encoder.encode(union(existing(key, Track.self), incoming))
            }
            for (field, key) in [("listeningHistory", "imusic.radioListeningHistory.v1"), ("searchHistory", "moumusic.searchHistory.v1")] {
                let old = defaults.stringArray(forKey: key) ?? []
                let incoming = root[field] as? [String] ?? []
                let known = Set(old)
                changes[key] = Array((old + incoming.filter { !known.contains($0) }).prefix(100))
            }
            let completedKey = "imusic.radio.completed.v1"
            let skippedKey = "imusic.radio.skipped.v1"
            let completed = defaults.stringArray(forKey: completedKey) ?? []
            let skipped = defaults.stringArray(forKey: skippedKey) ?? []
            var knownFeedback = Set(completed + skipped)
            for (field, key, current) in [("radioSkipped", skippedKey, skipped), ("radioCompleted", completedKey, completed)] {
                let incoming = root[field] as? [String] ?? []
                changes[key] = Array((current + incoming.filter { knownFeedback.insert($0).inserted }).prefix(100))
            }
            if let presets {
                let key = "moumusic.equalizer.customPresets"
                var all = try existing(key, MoumusicEqualizerCustomPreset.self)
                var ids = Set(all.map(\.id))
                all += presets.filter { ids.insert($0.id).inserted }
                changes[key] = try encoder.encode(all)
            }
            if var sync {
                let key = "imusic.lxSync.listData.v1"
                if let data = defaults.data(forKey: key) {
                    var local = try decoder.decode(LXSyncListData.self, from: data)
                    var ids = Set(local.userList.map(\.id))
                    local.userList += sync.userList.filter { ids.insert($0.id).inserted }
                    for path in [\LXSyncListData.defaultList, \LXSyncListData.loveList] {
                        var seen = Set(local[keyPath: path].map(\.id))
                        local[keyPath: path] += sync[keyPath: path].filter { seen.insert($0.id).inserted }
                    }
                    sync = local
                }
                changes[key] = try encoder.encode(sync)
            }
            if defaults.string(forKey: "imusic.lxSync.endpoint") == nil,
               let endpoint = root["lxSyncEndpoint"] as? String, let url = URLComponents(string: endpoint),
               ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil,
               url.user == nil, url.password == nil, url.query == nil, url.fragment == nil {
                changes["imusic.lxSync.endpoint"] = endpoint
            }
            if !sources.isEmpty {
                var installed: [LXSourceStore.Source] = []
                if FileManager.default.fileExists(atPath: sourcesURL.path) {
                    installed = try decoder.decode([LXSourceStore.Source].self, from: Data(contentsOf: sourcesURL))
                }
                let ids = Set(installed.map(\.id))
                let added = sources.filter { !ids.contains($0.id) }
                let selection = root["lxSourceSelection"] as? [String: Any]
                let enabled = selection?["lx.enabledSources"] as? [String] ?? []
                let restored = Set(added.map(\.id))
                changes["lx.enabledSources"] = (defaults.stringArray(forKey: "lx.enabledSources") ?? installed.map(\.id)) + enabled.filter(restored.contains)
                if defaults.string(forKey: "lx.selectedSource") == nil, let id = selection?["lx.selectedSource"] as? String, restored.contains(id) {
                    changes["lx.selectedSource"] = id
                }
                try FileManager.default.createDirectory(at: sourcesURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try encoder.encode(installed + added).write(to: sourcesURL, options: .atomic)
            }
            for (key, value) in changes { defaults.set(value, forKey: key) }
        }
    }
}
#endif
