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
    #expect(state.fail(nil, local: true))
    #expect(state.fail(first, local: false))
    #expect(!state.fail(first, local: false))
    #expect(!state.excluded.contains(second))
    #expect(state.fail(second, local: false))
    #expect(!state.fail(AudioRoute(script: "b", platform: "wy", tier: "128k"), local: false))
}

@Test func newBatchSkipsDisplayedAndSpreadsAdjacentArtists() {
    let tracks = [sample(1), sample(2), sample(3, artist: "B"), sample(2), sample(4)]
    let result = LocalRadioRecommendations.spread(tracks, excluding: [tracks[0].playbackKey])
    #expect(result.map(\.id) == [2, 3, 4])
}

@Test func playerLinksCannotUseUnknownSchemes() throws {
    let id = UUID()
    #expect(MusicLink(try #require(URL(string: "imusic://now-playing"))) == .player)
    #expect(MusicLink(try #require(URL(string: "moumusic://playlist/\(id)"))) == .playlist(id))
    #expect(MusicLink(try #require(URL(string: "https://now-playing"))) == nil)
    #expect(MusicLink(try #require(URL(string: "imusic://playlist/invalid"))) == nil)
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
