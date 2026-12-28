#if os(iOS)
import Foundation

enum RoamChannel: String, CaseIterable, Identifiable {
    case personal = "私人漫游"
    case familiar = "熟悉旋律"
    case discovery = "探索新歌"
    case similar = "相似歌曲"
    case offline = "离线漫游"
    var id: Self { self }
}

enum LocalRadioRecommendations {
    enum Unavailable: LocalizedError {
        case noListeningHistory
        case noMatchingTracks
        case noSimilarTracks

        var errorDescription: String? {
            switch self {
            case .noListeningHistory: return "在 iMusic 收藏或播放歌曲后，电台会推荐相似音乐。"
            case .noMatchingTracks: return "暂时无法在网易云曲库匹配你的收藏或听过的歌曲。"
            case .noSimilarTracks: return "暂未找到相似歌曲，试试收藏或收听其他歌曲。"
            }
        }
    }

    static func seeds(favorites: [Track], recent: [Track], listeningHistory: [String],
                      completed: Set<String> = [], skipped: Set<String> = []) -> [Track] {
        let counts = listeningHistory.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        let favorites = favorites.filter { !skipped.contains($0.playbackKey) }
        let eligible = recent.filter { !skipped.contains($0.playbackKey) }
        let frequent = (eligible + favorites).enumerated()
            .filter { counts[$0.element.playbackKey, default: 0] > 1 }
            .sorted {
                let left = counts[$0.element.playbackKey, default: 0]
                let right = counts[$1.element.playbackKey, default: 0]
                return left == right ? $0.offset < $1.offset : left > right
            }.map(\.element)
        var seen = Set<String>()
        var selected: [Track] = []
        // Give each source of listening preferences room in the first batch.
        let finished = eligible.filter { completed.contains($0.playbackKey) }
        let listened = eligible.filter { counts[$0.playbackKey] != nil }
        let preferred = finished + listened + eligible
        for group in [favorites, frequent, preferred] {
            let limit = selected.count + 2
            for track in group {
                if seen.insert(track.playbackKey).inserted { selected.append(track) }
                if selected.count == limit { break }
            }
        }
        for track in preferred + favorites {
            if selected.count == 6 { break }
            if seen.insert(track.playbackKey).inserted { selected.append(track) }
        }
        return selected
    }

    @MainActor
    static func daily() async throws -> [Track] {
        let account = AccountStore.shared
        let owner = account.profile?.userId
        let loggedIn = account.isLoggedIn
        let seeds = LocalPlaylistStore.shared.radioSeeds
        async let local = load(seeds: seeds)
        async let fresh = try? NeteaseAPI.personalizedNewSongs(limit: 12)
        var cloud: [Track] = []
        var cloudError: Error?
        if loggedIn {
            do { cloud = try await NeteaseAPI.dailyRecommendSongs() }
            catch { cloudError = error }
        }
        let similar: [Track]
        do { similar = try await local }
        catch {
            try Task.checkCancellation()
            similar = []
        }
        let discovery = await fresh ?? []
        try Task.checkCancellation()
        guard account.profile?.userId == owner, account.isLoggedIn == loggedIn else { throw CancellationError() }
        let day = Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0
        let library = LocalPlaylistStore.shared
        let mix = dailyMix(similar: similar, cloud: cloud, day: day, discovery: discovery,
                           excluded: library.skipped)
        if !mix.isEmpty { return mix }
        let localTracks = familiarTracks(library)
        if localTracks.isEmpty { throw cloudError ?? Unavailable.noListeningHistory }
        return Array(localTracks.prefix(30))
    }

    static func dailyMix(similar: [Track], cloud: [Track], day: Int,
                         discovery: [Track] = [], excluded: Set<String> = []) -> [Track] {
        let start = similar.isEmpty ? 0 : day % similar.count
        let rotated = similar.dropFirst(start) + similar.prefix(start)
        return mix([Array(rotated), cloud, discovery], pattern: [0, 0, 1, 0, 2, 0, 1, 0, 0, 1, 0, 2, 0, 0, 1, 0, 2, 0, 1, 0],
                   excluded: excluded, limit: 30)
    }

    static func mix(_ pools: [[Track]], pattern: [Int], excluded: Set<String>, limit: Int) -> [Track] {
        var seen = excluded
        var result: [Track] = []
        var positions = Array(repeating: 0, count: pools.count)
        while result.count < limit {
            let before = result.count
            for index in pattern where pools.indices.contains(index) {
                while positions[index] < pools[index].count {
                    let track = pools[index][positions[index]].normalizedForLXPlayback()
                    positions[index] += 1
                    guard seen.insert(track.playbackKey).inserted else { continue }
                    result.append(track)
                    break
                }
                if result.count == limit { break }
            }
            if result.count == before { break }
        }
        return result
    }

    @MainActor static func heartbeat() async throws -> [Track] {
        let library = LocalPlaylistStore.shared
        let seeds = library.radioSeeds
        guard !seeds.isEmpty else { throw Unavailable.noListeningHistory }
        let similar = (try? await load(seeds: seeds)) ?? []
        try Task.checkCancellation()
        let familiar = seeds + familiarTracks(library).prefix(30)
        if similar.isEmpty { ToastCenter.shared.show("相似推荐暂不可用，先播放熟悉的歌曲") }
        let result = mix([Array(familiar), similar], pattern: [0, 1, 1, 0, 1], excluded: library.skipped, limit: 30)
        guard !result.isEmpty else { throw Unavailable.noSimilarTracks }
        return result
    }

    @MainActor static func familiarTracks(_ library: LocalPlaylistStore) -> [Track] {
        mix([library.favoriteTracks, library.recentTracks, library.playlists.flatMap(\.tracks)],
            pattern: [0, 1, 2], excluded: library.skipped, limit: 500)
    }

    static func spread(_ candidates: [Track], excluding: Set<String>) -> [Track] {
        var pool = mix([candidates], pattern: [0], excluded: excluding, limit: 120)
        var result: [Track] = []
        while !pool.isEmpty && result.count < 30 {
            let artist = result.last?.artistNames
            let index = pool.firstIndex { $0.artistNames != artist } ?? 0
            result.append(pool.remove(at: index))
        }
        return result
    }

    @MainActor static func radio(seeds: [Track], offset: Int = 0,
                                 channel: RoamChannel = .personal, excluding: Set<String> = []) async throws -> [Track] {
        let library = LocalPlaylistStore.shared
        let removed = library.skipped.union(excluding)
        if channel == .offline {
            let downloads = DownloadManager.shared.records.filter { FileManager.default.fileExists(atPath: $0.fileURL.path) }
            return spread(downloads.map(\.track).shuffled(), excluding: removed)
        }
        let familiar = familiarTracks(library)
        if channel == .familiar { return spread(familiar, excluding: removed) }
        async let fresh = try? NeteaseAPI.personalizedNewSongs(limit: 24)
        let similar = (try? await load(seeds: seeds, offset: offset)) ?? []
        let discovery = await fresh ?? []
        try Task.checkCancellation()
        let heard = Set(library.recentTracks.prefix(10).map(\.playbackKey))
        var blocked = removed.union(heard).union(seeds.map(\.playbackKey))
        if channel == .discovery { blocked.formUnion(familiar.map(\.playbackKey)) }
        let pools = channel == .similar ? [similar] : [similar, discovery]
        let picks = mix(pools, pattern: [0, 0, 1], excluded: blocked, limit: 60)
        if !picks.isEmpty { return spread(picks, excluding: removed) }
        guard channel == .personal else { throw Unavailable.noSimilarTracks }
        let fallback = spread(familiar, excluding: removed)
        if fallback.isEmpty { throw seeds.isEmpty ? Unavailable.noListeningHistory : Unavailable.noSimilarTracks }
        return fallback
    }

    static func reason(for track: Track, seeds: [Track]) -> String {
        let identity = ListeningTrackIdentity(track: track)
        for seed in seeds {
            if let artist = seed.artists.first(where: { identity.artists.contains($0.name) }) {
                return "你常听的歌手 · \(artist.name)"
            }
            if !identity.versions.isDisjoint(with: ListeningTrackIdentity(track: seed).versions) {
                return "与你听过的《\(seed.name)》版本风格相近"
            }
        }
        return "根据收藏和近期收听拓展曲目，穿插新歌探索"
    }

    static func load(seeds: [Track], offset: Int = 0) async throws -> [Track] {
        try Task.checkCancellation()
        guard !seeds.isEmpty else { throw Unavailable.noListeningHistory }
        let cookies = NeteaseClient.shared.scopedCookies()
        let links = await MainActor.run { ListeningSyncStore.shared.summary.links ?? [:] }
        let matches = await withTaskGroup(of: (Int, Result<Int?, Error>).self) { group in
            for (index, seed) in seeds.enumerated() {
                group.addTask {
                    let identity = ListeningTrackIdentity(track: seed)
                    if let id = identity.neteaseID ?? identity.catalogKey.flatMap({ links[$0] }) {
                        return (index, .success(id))
                    }
                    do {
                        return (index, .success(try await NeteaseAPI.matchListeningTrack(identity, using: cookies)))
                    } catch {
                        return (index, .failure(error))
                    }
                }
            }
            var matches: [(Int, Result<Int?, Error>)] = []
            for await match in group { matches.append(match) }
            return matches.sorted { $0.0 < $1.0 }.map(\.1)
        }
        try Task.checkCancellation()
        var seen = Set<Int>()
        let seedIDs = matches.compactMap { try? $0.get() }.filter { seen.insert($0).inserted }
        if seedIDs.isEmpty {
            for case .failure(let error) in matches { throw error }
            throw Unavailable.noMatchingTracks
        }

        let batches = await withTaskGroup(of: (Int, Result<[Track], Error>).self) { group in
            for (index, id) in seedIDs.enumerated() {
                group.addTask {
                    do {
                        return (index, .success(try await NeteaseAPI.similarSongs(id: id, limit: 12, offset: offset)))
                    } catch {
                        return (index, .failure(error))
                    }
                }
            }
            var batches: [(Int, Result<[Track], Error>)] = []
            for await batch in group { batches.append(batch) }
            return batches.sorted { $0.0 < $1.0 }.map(\.1)
        }
        try Task.checkCancellation()
        let tracks = merge(batches.compactMap { try? $0.get() }, excluding: Set(seedIDs))
        if tracks.isEmpty {
            for case .failure(let error) in batches { throw error }
            throw Unavailable.noSimilarTracks
        }
        let identities = seeds.map { ListeningTrackIdentity(track: $0) }
        let artists = Set(identities.flatMap(\.artists))
        let versions = Set(identities.flatMap(\.versions))
        let ranked = tracks.enumerated().map { index, track in
            let item = ListeningTrackIdentity(track: track)
            let score = (artists.isDisjoint(with: item.artists) ? 0 : 2) + (versions.isDisjoint(with: item.versions) ? 0 : 1)
            return (index, score, track)
        }
        return ranked.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }.map { $0.2 }
    }

    static func merge(_ batches: [[Track]], excluding seedIDs: Set<Int>) -> [Track] {
        var result: [Track] = []
        var seen = seedIDs
        for index in 0..<(batches.map(\.count).max() ?? 0) {
            for batch in batches where batch.indices.contains(index) {
                let track = batch[index]
                if track.id > 0, seen.insert(track.id).inserted {
                    result.append(track.normalizedForLXPlayback())
                }
            }
        }
        return result
    }
}
#endif
