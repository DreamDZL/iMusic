import AVFoundation
import Foundation
import Testing
@testable import KumoneCore

private func sample(_ id: Int, artist: String = "A") -> Track {
    Track(id: id, name: "Example \(id)", artists: [ArtistRef(id: id, name: artist)],
          album: AlbumRef(id: 1, name: "Example", picUrl: nil), durationMS: 180000, source: "wy")
}

@Test func mediaFailureHasAFiniteBudgetAndExcludesOnlyFailedTiers() {
    var state = RouteAttempts()
    let first = AudioRoute(script: "a", platform: "wy", tier: "flac")
    let second = AudioRoute(script: "a", platform: "wy", tier: "320k")
    let skipLocal = state.fail(nil, local: true)
    #expect(skipLocal)
    let tryAlternate = state.fail(first, local: false)
    #expect(tryAlternate)
    let repeatFailure = !state.fail(first, local: false)
    #expect(repeatFailure)
    #expect(!state.excluded.contains(second))
    let lastRetry = state.fail(second, local: false)
    #expect(lastRetry)
    let exhausted = !state.fail(AudioRoute(script: "b", platform: "wy", tier: "128k"), local: false)
    #expect(exhausted)
}

@Test func retryLowersTheTierOnceAndNeverReusesAnExcludedRoute() {
    let tiers = ["128k", "320k", "flac", "flac24bit"]
    let failed = AudioRoute(script: "one", platform: "wy", tier: "320k")
    let lower = RouteAttempts.tier(best: "flac", ascending: tiers, excluded: [],
                                   script: "one", platform: "wy", retry: true)
    #expect(lower == "320k")
    let skip = RouteAttempts.tier(best: "flac", ascending: tiers, excluded: [failed],
                                  script: "one", platform: "wy", retry: true)
    #expect(skip == "128k")
    let single = RouteAttempts.tier(best: "128k", ascending: tiers, excluded: [],
                                    script: "one", platform: "wy", retry: true)
    #expect(single == "128k")
    let blocked = RouteAttempts.tier(best: "320k", ascending: ["320k"], excluded: [failed],
                                     script: "one", platform: "wy", retry: true)
    #expect(blocked == nil)
}

@Test func newBatchSkipsDisplayedAndSpreadsAdjacentArtists() {
    let tracks = [sample(1), sample(2), sample(3, artist: "B"), sample(2), sample(4)]
    let result = LocalRadioRecommendations.spread(tracks, excluding: [tracks[0].playbackKey])
    #expect(result.map(\.id) == [2, 3, 4])
}

@Test func playerLinksCannotUseUnknownSchemes() throws {
    let id = UUID()
    do {
        let url = try #require(URL(string: "imusic://now-playing"))
        #expect(MusicLink(url) == .player)
    }
    do {
        let url = try #require(URL(string: "moumusic://playlist/\(id)"))
        #expect(MusicLink(url) == .playlist(id))
    }
    do {
        let url = try #require(URL(string: "https://now-playing"))
        #expect(MusicLink(url) == nil)
    }
    do {
        let url = try #require(URL(string: "imusic://playlist/invalid"))
        #expect(MusicLink(url) == nil)
    }
}

@MainActor @Test func userFeedbackCanBeUndoneAndListensSurviveRestart() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let library = LocalPlaylistStore(defaults: defaults)
    let track = sample(1)
    library.recordRadioFeedback(track, finished: false)
    #expect(library.skipped.contains(track.playbackKey))
    library.restoreFeedback(track)
    library.recordQualifiedListen(track)
    library.recordQualifiedListen(track)
    let restored = LocalPlaylistStore(defaults: defaults)
    #expect(restored.listens.total == 2)
    #expect(restored.listens.frequent == [track])
    #expect(restored.skipped.isEmpty)
}

@Test func generatedPCMHasDetectableFormat() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800))
    buffer.frameLength = 4800
    for i in 0..<4800 { buffer.floatChannelData?[0][i] = Float(sin(Double(i) * 0.05) * 0.05) }
    do {
        let output = try AVAudioFile(forWriting: url, settings: format.settings)
        try output.write(from: buffer)
    }
    let asset = AVURLAsset(url: url)
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    let track = try #require(tracks.first)
    let description = await PlaybackRoutes.format(track)
    #expect(description?.contains("48 kHz") == true)
}

@Test func legacyListeningEventMigratesAndConfirmationIsAccountScoped() throws {
    let identity = ListeningTrackIdentity(track: sample(3).withSource("tx"))
    let event = ListeningSyncEvent(id: UUID(), track: identity, sourceID: 0, seconds: 73)
    var queue = ListeningSyncQueue()
    queue.pending = [event]
    let encoded = try JSONEncoder().encode(queue)
    var old = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    var events = try #require(old["pending"] as? [[String: Any]])
    var track = try #require(events[0]["track"] as? [String: Any])
    track.removeValue(forKey: "catalogKey")
    events[0]["track"] = track
    old["pending"] = events
    let oldJSON = try JSONSerialization.data(withJSONObject: old)
    let legacy = try JSONDecoder().decode(ListeningSyncQueue.self, from: oldJSON)
    #expect(legacy.pending.first?.track.catalogKey == nil)
    #expect(legacy.pending.first?.seconds == 73)
    queue.markUnmatched(event)
    let wrong = queue.confirm(event.id, as: sample(4))
    #expect(!wrong)
    let accepted = queue.confirm(event.id, as: sample(3))
    let duplicate = queue.confirm(event.id, as: sample(3))
    #expect(accepted && !duplicate)
    #expect(queue.pending.count == 1)
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let files = ListeningSyncFiles(directory: directory)
    try files.save(queue, accountID: 42)
    var restored = try files.load(accountID: 42)
    let other = try files.load(accountID: 43)
    #expect(restored.mappedID(for: identity) == 3)
    #expect(other.mappedID(for: identity) == nil)
    restored.pending[0].inFlight = true
    restored.recoverInterruptedSubmissions()
    restored.recoverInterruptedSubmissions()
    #expect(restored.pending.isEmpty)
    #expect(restored.uncertain?.count == 1)
    restored.forgetLinks()
    #expect(restored.mappedID(for: identity) == nil)
}

@Test func savedQueueRestoresDuplicateAndPositionWithOldFileFallback() throws {
    let tracks = [sample(1), sample(2), sample(1)]
    var state = PersistedPlaybackState(queue: tracks, queueItemIDs: ["a", "b", "c"],
        shuffledQueue: [tracks[0], tracks[2], tracks[1]], shuffledItemIDs: ["a", "c", "b"],
        playNextItemIDs: ["d"], currentIndex: 1, currentItemID: "c", currentID: 1,
        currentKey: tracks[2].playbackKey, repeatMode: "all", shuffle: true,
        recentContexts: nil, playNextQueue: [sample(4)], resumeSeconds: 73)
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()
    let restored = try decoder.decode(PersistedPlaybackState.self, from: encoder.encode(state))
    let index = PlaybackQueuePolicy.restoredIndex(persistedIndex: nil, currentItemID: restored.currentItemID,
        currentKey: restored.currentKey, currentID: restored.currentID,
        in: restored.shuffledQueue ?? [], itemIDs: restored.shuffledItemIDs ?? [])
    #expect(index == 1)
    #expect(restored.resumeSeconds == 73)
    #expect(restored.playNextQueue?.first?.id == 4)
    state.resumeSeconds = nil
    let legacy = try decoder.decode(PersistedPlaybackState.self, from: encoder.encode(state))
    #expect(legacy.resumeSeconds == nil)
}

@Test func transitionIsBoundedAndRespectsShortTracks() {
    #expect(LocalTransition.off.overlap(remaining: 0, duration: 180) == nil)
    #expect(LocalTransition.continuous.overlap(remaining: 1, duration: 180) == nil)
    #expect(LocalTransition.continuous.overlap(remaining: 0, duration: 180) == 0)
    #expect(LocalTransition.fade.overlap(remaining: 2, duration: 9) == nil)
    #expect(LocalTransition.fade.overlap(remaining: 2, duration: 180) == 2)
    for elapsed in [-1.0, 0, 1.5, 3, 6] {
        let gains = LocalTransition.gains(elapsed: elapsed, duration: 3)
        #expect(gains.incoming >= 0 && gains.outgoing >= 0)
        #expect(gains.incoming + gains.outgoing == 1)
    }
}

@MainActor @Test func alternateScriptPrecedesDowngradeAndManualSelectionIsHonored() async throws {
    func fixture(_ id: String) -> LXSourceStore.Source {
        LXSourceStore.Source(id: id, name: id, description: "", version: "1", author: "", homepage: "",
            script: #"""
                lx.on(lx.EVENT_NAMES.request, ({info}) => 'https://fixture.invalid/' + info.type)
                lx.send(lx.EVENT_NAMES.inited, {sources:{wy:{type:'music',actions:['musicUrl'],qualitys:['128k','320k','flac']}}})
                """#, sourceURL: nil)
    }
    let sources = [fixture("first"), fixture("second")]
    let resolver = LXUserAPIService(sourceSnapshot: { (0, sources) }, platformFallbackEnabled: { false })
    let track = sample(1)
    let first = try await resolver.resolveMusicURL(for: track, quality: "lossless")
    let route = try #require(first.route)
    #expect(route.script == "first")
    #expect(route.tier == "flac")
    let alternative = try await resolver.resolveMusicURL(for: track, quality: "lossless", excluded: [route])
    #expect(alternative.route?.script == "second")
    #expect(alternative.quality == "flac")
    let pinned = try await resolver.resolveMusicURL(for: track, quality: "lossless", excluded: [route],
                                                   preferredScript: "first")
    #expect(pinned.route?.script == "first")
    #expect(pinned.quality == "320k")
    #expect(!pinned.qualityIsVerified)
}

@MainActor @Test func sourceReturningOnlyLowerTierCanRecoverOnRetry() async throws {
    let source = LXSourceStore.Source(id: "tier", name: "fixture", description: "", version: "1",
        author: "", homepage: "", script: #"""
        lx.on(lx.EVENT_NAMES.request, ({info}) => {
            if (info.type !== '320k') throw new Error('unsupported tier')
            return 'https://fixture.invalid/320k'
        })
        lx.send(lx.EVENT_NAMES.inited, {sources:{wy:{type:'music',actions:['musicUrl'],qualitys:['320k','flac']}}})
        """#, sourceURL: nil)
    let resolver = LXUserAPIService(sourceSnapshot: { (0, [source]) }, platformFallbackEnabled: { false })
    let initial = try? await resolver.resolveMusicURL(for: sample(1), quality: "lossless")
    #expect(initial == nil)
    let retry = try await resolver.resolveMusicURL(for: sample(1), quality: "lossless", retry: true)
    #expect(retry.quality == "320k")
    #expect(!retry.qualityIsVerified)
}
