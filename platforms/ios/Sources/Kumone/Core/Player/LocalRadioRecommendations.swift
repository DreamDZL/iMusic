#if os(iOS)
import Foundation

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

    static func seeds(favorites: [Track], recent: [Track], listeningHistory: [String]) -> [Track] {
        let counts = listeningHistory.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        let frequent = (recent + favorites).enumerated()
            .filter { counts[$0.element.playbackKey, default: 0] > 1 }
            .sorted {
                let left = counts[$0.element.playbackKey, default: 0]
                let right = counts[$1.element.playbackKey, default: 0]
                return left == right ? $0.offset < $1.offset : left > right
            }.map(\.element)
        var seen = Set<String>()
        var selected: [Track] = []
        // Give each source of listening preferences room in the first batch.
        for group in [favorites, frequent, recent] {
            let limit = selected.count + 2
            for track in group {
                if seen.insert(track.playbackKey).inserted { selected.append(track) }
                if selected.count == limit { break }
            }
        }
        for track in favorites + recent {
            if selected.count == 6 { break }
            if seen.insert(track.playbackKey).inserted { selected.append(track) }
        }
        return selected
    }

    static func load(seeds: [Track]) async throws -> [Track] {
        guard !seeds.isEmpty else { throw Unavailable.noListeningHistory }
        let cookies = NeteaseClient.shared.scopedCookies()
        let matches = await withTaskGroup(of: (Int, Result<Int?, Error>).self) { group in
            for (index, seed) in seeds.enumerated() {
                group.addTask {
                    let identity = ListeningTrackIdentity(track: seed)
                    if let id = identity.neteaseID { return (index, .success(id)) }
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
                        return (index, .success(try await NeteaseAPI.similarSongs(id: id, limit: 12)))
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
        return tracks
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
