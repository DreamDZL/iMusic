import Foundation
import Testing
@testable import KumoneCore

@Test func listeningSyncRequiresMoreThanAQuickSkip() {
    var playback = ListeningPlayback()
    playback.sample(position: 0, uptime: 0, rate: 1, isPlaying: true)
    playback.sample(position: 8, uptime: 8, rate: 1, isPlaying: true)
    #expect(!playback.qualifiesForSync(trackDuration: 180))
    #expect(playback.qualifiesForSync(trackDuration: 16))
    #expect(!playback.qualifiesForSync(trackDuration: 0))
    playback.sample(position: 30, uptime: 30, rate: 1, isPlaying: true)
    #expect(playback.qualifiesForSync(trackDuration: 180))
}
@Suite struct ListeningSyncTests {
    #if os(iOS)
    @MainActor @Test func largeLibraryBackupSearchAndRotation() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let absent = directory.appendingPathComponent("absent")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let tracks = (1...3000).map { makeTrack($0, title: "Song \($0)") }
        let library = LocalPlaylistStore(defaults: defaults)
        let id = try #require(library.create(name: "Large", tracks: tracks))
        library.recordRecent(tracks[0])
        library.recordRadioFeedback(tracks[0], finished: false)
        let backup = try LibraryBackup.export(defaults: defaults, sourcesURL: absent, downloadsURL: absent, collectionsURL: absent)
        for n in 1...4 {
            _ = try BackupHistory.save(backup, in: directory, now: Date(timeIntervalSince1970: Double(10000 + n)))
        }
        let files = BackupHistory.snapshots(in: directory)
        #expect(files.count == 3)
        #expect(files.last?.lastPathComponent == "iMusic-10002000.json")
        let preview = try await LibraryRestore.preview(try #require(files.first))
        defaults.removePersistentDomain(forName: suite)
        try LibraryRestore.Contents(preview.data).merge(defaults: defaults, sourcesURL: absent)
        let restored = LocalPlaylistStore(defaults: defaults)
        let songs = try #require(restored.playlist(id: id)?.tracks)
        #expect(songs.count == 3000)
        #expect(LocalPlaylistDetailView.filteredTracks(songs, query: " song 3000 ").map(\.id) == [3000])
        #expect(restored.skipped.contains(tracks[0].playbackKey))
        restored.recordRadioFeedback(tracks[0], finished: true)
        try LibraryRestore.Contents(preview.data).merge(defaults: defaults, sourcesURL: absent)
        #expect(!LocalPlaylistStore(defaults: defaults).skipped.contains(tracks[0].playbackKey))
        try LibraryRestore.checkSize(LibraryRestore.limit)
        #expect(throws: LibraryRestore.Failure.self) { try LibraryRestore.checkSize(LibraryRestore.limit + 1) }
        #expect(throws: LibraryRestore.Failure.self) { try BackupHistory.save(Data("{}".utf8), in: directory) }
        #expect(BackupHistory.snapshots(in: directory) == files)
    }

    @MainActor @Test func removingPlaylistKeepsSinglesAndSharedFilesAndRollsBackOnFailure() throws {
        let batch = DownloadManager.Batch(id: "a", title: "A", coverURL: nil, trackKeys: ["1", "2", "3", "4"])
        let other = DownloadManager.Batch(id: "b", title: "B", coverURL: nil, trackKeys: ["2", "5"])
        let lists = DownloadManager.Collections(playlists: [batch, other], singles: ["3"])
        let keys = lists.exclusiveKeys(of: batch)
        #expect(keys == Set(["1", "4"]))
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: directory) }
        let files = batch.trackKeys.map { directory.appendingPathComponent($0) }
        for file in files { try Data([1]).write(to: file) }
        let targets = files.filter { keys.contains($0.lastPathComponent) }
        #expect(throws: CocoaError.self) {
            try DownloadManager.stageRemoval(targets) { throw CocoaError(.fileWriteOutOfSpace) }
        }
        #expect(files.allSatisfy { manager.fileExists(atPath: $0.path) })
        try DownloadManager.stageRemoval(targets) {}
        let kept = try manager.contentsOfDirectory(atPath: directory.path).sorted()
        #expect(kept == ["2", "3"])
    }

    @Test func interruptedDeletionFollowsCommittedManifest() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let song = directory.appendingPathComponent("song.mp3")
        let removed = directory.appendingPathComponent("removed.mp3.removing")
        try Data([1]).write(to: song.appendingPathExtension("removing"))
        try Data([2]).write(to: removed)
        try DownloadManager.recoverDeletions(in: directory, retained: [song.lastPathComponent])
        try DownloadManager.recoverDeletions(in: directory, retained: [song.lastPathComponent])
        let recovered = try Data(contentsOf: song)
        #expect(recovered == Data([1]))
        #expect(!FileManager.default.fileExists(atPath: removed.path))
    }

    @Test func queueRecoveryPreservesQualityAndFailuresAndSkipsSavedTracks() throws {
        let first = DownloadManager.Job(track: makeTrack(1), quality: "standard")
        let second = DownloadManager.Job(track: makeTrack(2), quality: "lossless", failure: "retry")
        let queue = DownloadManager.QueueSnapshot(jobs: [first, second, second], batchTracks: [first.track.playbackKey: first.track])
        let data = try JSONEncoder().encode(queue)
        let restored = try JSONDecoder().decode(DownloadManager.QueueSnapshot.self, from: data)
        let pending = restored.remaining(saved: [first.track.playbackKey])
        #expect(pending.count == 1)
        #expect(pending.first?.quality == "lossless")
        #expect(pending.first?.failure == "retry")
        #expect(restored.batchTracks[first.track.playbackKey]?.id == 1)
    }

    @Test func dailyRecommendationWeightsAndExclusions() {
        let similar = (1...35).map { makeTrack($0) }
        let cloud = (101...130).map { makeTrack($0) }
        let fresh = (201...212).map { makeTrack($0) }
        let mixed = LocalRadioRecommendations.dailyMix(similar: similar, cloud: cloud, day: 0, discovery: fresh,
                                                        excluded: [similar[0].playbackKey])
        #expect(mixed.count == 30)
        #expect(mixed.prefix(20).filter { $0.id < 100 }.count == 12)
        #expect(mixed.prefix(20).filter { $0.id > 200 }.count == 3)
        #expect(!mixed.contains { $0.id == 1 })
    }

    @MainActor @Test func exportedLibraryRestoresIntoExistingLibrary() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        let library = LocalPlaylistStore(defaults: defaults)
        let song = makeTrack(33, source: "tx")
        let saved = try #require(library.create(name: "saved", tracks: [song]))
        let data = try LibraryBackup.export(defaults: defaults, sourcesURL: url, downloadsURL: url, collectionsURL: url)
        try data.write(to: url)
        let preview = try await LibraryRestore.preview(url)
        defaults.removePersistentDomain(forName: suite)
        let local = try #require(LocalPlaylistStore(defaults: defaults).create(name: "local"))
        let backup = try LibraryRestore.Contents(preview.data)
        try backup.merge(defaults: defaults, sourcesURL: url)
        try backup.merge(defaults: defaults, sourcesURL: url)
        let restored = LocalPlaylistStore(defaults: defaults)
        #expect(restored.playlists.map(\.id) == [local, saved])
        #expect(restored.playlists.last?.tracks.first?.playbackKey == song.playbackKey)
    }

    @Test func dailyMixRotatesAndKeepsBothSourcesWithoutDuplicates() {
        let local = [makeTrack(1), makeTrack(2), makeTrack(3)]
        let cloud = [makeTrack(2), makeTrack(4)]
        #expect(LocalRadioRecommendations.dailyMix(similar: local, cloud: cloud, day: 1).map(\.id) == [2, 3, 4, 1])
        #expect(LocalRadioRecommendations.dailyMix(similar: [], cloud: cloud, day: 1).map(\.id) == [2, 4])
        #expect(LocalRadioRecommendations.dailyMix(similar: local, cloud: [], day: 2).map(\.id) == [3, 1, 2])
    }

    @Test func completedAndQualifiedSongsOutrankQuickSkips() {
        let recent = [makeTrack(1), makeTrack(2), makeTrack(3), makeTrack(4)]
        let seeds = LocalRadioRecommendations.seeds(favorites: [], recent: recent,
            listeningHistory: [recent[2].playbackKey], completed: [recent[3].playbackKey], skipped: [recent[0].playbackKey])
        #expect(seeds.map(\.id) == [4, 3, 2])
        var playback = ListeningPlayback()
        playback.sample(position: 0, uptime: 0, rate: 2, isPlaying: true)
        playback.sample(position: 90, uptime: 1, rate: 2, isPlaying: true)
        #expect(!playback.heardMost(of: 100))
        playback.sample(position: 170, uptime: 41, rate: 2, isPlaying: true)
        #expect(playback.heardMost(of: 100))
    }

    @Test func radioUsesFavoritesFrequentListeningAndRecencyAcrossCatalogues() {
        let qq = makeTrack(21, source: "tx")
        let kugou = makeTrack(21, source: "kg")
        let favoriteOnly = makeTrack(22)
        let recentOnly = makeTrack(23)
        let often = makeTrack(24)
        let moreOften = makeTrack(25)
        let seeds = LocalRadioRecommendations.seeds(
            favorites: [qq, favoriteOnly],
            recent: [recentOnly, qq, kugou, often, moreOften, makeTrack(26)],
            listeningHistory: [often, often, moreOften, moreOften, moreOften].map(\.playbackKey)
        )
        #expect(seeds.map(\.playbackKey) == [qq, favoriteOnly, moreOften, often, recentOnly, kugou].map(\.playbackKey))
    }

    @Test func radioInterleavesBatchesAndExcludesEverySeedAndDuplicate() {
        let batches = [
            [makeTrack(3), makeTrack(2), makeTrack(4), makeTrack(3)],
            [makeTrack(5), makeTrack(1), makeTrack(3), makeTrack(6)],
        ]
        let result = LocalRadioRecommendations.merge(batches, excluding: [1, 2])
        #expect(result.map(\.id) == [3, 5, 4, 6])
        #expect(result.allSatisfy { $0.source == "wy" })
    }

    @MainActor @Test func radioQualifiedListeningPersistsAcrossLaunchesWithoutAccount() throws {
        let suite = "iMusic-radio-tests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LocalPlaylistStore(defaults: defaults)
        let frequentlyPlayed = makeTrack(7, source: "tx")
        let mostRecent = makeTrack(7, source: "kg")
        store.recordRecent(frequentlyPlayed)
        store.recordQualifiedListen(frequentlyPlayed)
        store.recordQualifiedListen(frequentlyPlayed)
        store.recordRecent(mostRecent)
        let restored = LocalPlaylistStore(defaults: defaults)
        #expect(restored.radioSeeds.map(\.playbackKey) == [frequentlyPlayed, mostRecent].map(\.playbackKey))
        #expect(restored.favoriteTracks.isEmpty)
    }
    #endif

    @Test func measuresElapsedAudioAcrossPauseBufferAndSeeks() {
        var playback = ListeningPlayback()
        playback.sample(position: 0, uptime: 0, rate: 1, isPlaying: true)
        playback.sample(position: 2, uptime: 2, rate: 1, isPlaying: false)
        playback.sample(position: 2, uptime: 300, rate: 1, isPlaying: false)
        playback.sample(position: 2, uptime: 310, rate: 1, isPlaying: true)
        playback.sample(position: 4, uptime: 312, rate: 1, isPlaying: true)
        playback.discontinuity()
        playback.sample(position: 160, uptime: 313, rate: 2, isPlaying: true)
        playback.sample(position: 164, uptime: 315, rate: 2, isPlaying: true)
        playback.discontinuity()
        playback.sample(position: 1, uptime: 316, rate: 0.5, isPlaying: true)
        playback.sample(position: 2, uptime: 318, rate: 0.5, isPlaying: false)
        #expect(playback.reportableSeconds == 8)
    }

    @Test func clockJumpsAndStallsDoNotAddListeningTime() {
        var playback = ListeningPlayback()
        playback.sample(position: 10, uptime: 1, rate: 1, isPlaying: true)
        playback.sample(position: 70, uptime: 2, rate: 1, isPlaying: true)
        playback.sample(position: 70, uptime: 9, rate: 1, isPlaying: true)
        playback.sample(position: 8, uptime: 10, rate: 1, isPlaying: true)
        #expect(playback.reportableSeconds == 0)
        playback.sample(position: 9, uptime: 11, rate: 1, isPlaying: false)
        playback.sample(position: 9, uptime: 12, rate: 1, isPlaying: false)
        #expect(playback.reportableSeconds == 1)
        #expect(ListeningPlayback().id != playback.id)
    }

    @Test func foreignIDsRequireAUniqueTitleArtistAndDurationMatch() {
        let foreign = makeTrack(40, title: "Ｓong", artists: ["One", "Two"], source: "tx")
        let identity = ListeningTrackIdentity(track: foreign)
        #expect(identity.neteaseID == nil)
        let match = makeTrack(41, title: "Song", artists: ["Two", "one"], duration: 181_000)
        let partialArtists = makeTrack(42, title: "Song", artists: ["One"])
        let live = makeTrack(43, title: "Song (Live)", artists: ["One", "Two"])
        let otherLength = makeTrack(44, title: "Song", artists: ["One", "Two"], duration: 190_000)
        let unknownLength = makeTrack(45, title: "Song", artists: ["One", "Two"], duration: 0)
        let noArtists = makeTrack(46, title: "Song", artists: [])
        let mismatches = [partialArtists, live, otherLength, unknownLength, noArtists]
        #expect(identity.uniqueMatch(in: mismatches) == nil)
        #expect(identity.uniqueMatch(in: mismatches + [match, match]) == 41)
        #expect(identity.uniqueMatch(in: [match, makeTrack(47, title: "Song", artists: ["One", "Two"])]) == nil)
    }

    @Test func nativeIDsAndObservedDurationAreKept() {
        let native = ListeningTrackIdentity(track: makeTrack(40, source: "netease"))
        #expect(native.neteaseID == 40)
        #expect(ListeningTrackIdentity(track: makeTrack(41)).neteaseID == 41)
        let foreign = makeTrack(50, duration: 0, source: "kg")
        #expect(ListeningTrackIdentity(track: foreign, observedDuration: 180).durationMS == 180_000)
        #expect(ListeningTrackIdentity(track: foreign, observedDuration: .infinity).durationMS == 0)
    }

    @Test func albumOnlyLiveAndRemixMarkersMustMatch() {
        let live = makeTrack(10, source: "kw", album: "巡回演唱会")
        let studio = makeTrack(11, album: "Original Album")
        let remix = makeTrack(12, album: "Remix Edition")
        let otherLive = makeTrack(13, album: "Live Tour")
        let identity = ListeningTrackIdentity(track: live)
        #expect(identity.uniqueMatch(in: [studio, remix]) == nil)
        #expect(identity.uniqueMatch(in: [studio, remix, otherLive]) == 13)
        #expect(ListeningTrackIdentity(track: studio).uniqueMatch(in: [otherLive]) == nil)
    }

    @Test func versionMarkersInAnyAliasOrTranslatedSubtitleMatter() throws {
        let json = #"{"id":10,"name":"Song","ar":[{"id":1,"name":"One"}],"al":{"id":1,"name":"Album"},"dt":180000,"alia":["Alternate name","Acoustic"],"tns":["重制"]}"#
        let track = try JSONDecoder().decode(Track.self, from: Data(json.utf8)).withSource("kg")
        let identity = ListeningTrackIdentity(track: track)
        #expect(identity.versions == ["acoustic", "remaster"])
        #expect(identity.uniqueMatch(in: [makeTrack(11, album: "Acoustic Collection")]) == nil)
        #expect(identity.uniqueMatch(in: [makeTrack(12, album: "Acoustic Remaster")]) == 12)
    }

    @Test func queueSurvivesRestartAndSeparatesAccounts() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = ListeningSyncFiles(directory: directory)
        var pending = makeEvent()
        var queue = try files.load(accountID: 11)
        queue.pending = [pending]
        queue.complete(pending, result: .retryable, now: Date(timeIntervalSince1970: 100))
        pending = try #require(queue.pending.first)
        #expect(pending.retryAfter == Date(timeIntervalSince1970: 115))

        var interrupted = makeEvent()
        interrupted.inFlight = true
        queue.pending.append(interrupted)
        try files.save(queue, accountID: 11)
        #expect(try files.load(accountID: 22).pending.isEmpty)

        var loaded = try files.load(accountID: 11)
        loaded.recoverInterruptedSubmissions()
        loaded.recoverInterruptedSubmissions()
        #expect(loaded.pending == [pending])
        #expect(loaded.uncertainCount == 1)
        #expect(loaded.acceptedCount == 0)
    }

    @Test func onlyConfirmedResultsCountAndRepeatedCompletionIsHarmless() {
        var queue = ListeningSyncQueue()
        let uncertain = makeEvent()
        let confirmed = makeEvent()
        let unmatched = makeEvent()
        queue.pending = [uncertain, confirmed, unmatched]
        let date = Date(timeIntervalSince1970: 1_000)

        queue.complete(uncertain, result: .uncertain, now: date)
        queue.complete(confirmed, result: .accepted, now: date)
        queue.complete(confirmed, result: .accepted, now: date)
        queue.markUnmatched(unmatched)
        #expect(queue.pending.isEmpty)
        #expect(queue.uncertainCount == 1)
        #expect(queue.unmatchedCount == 1)
        #expect(queue.acceptedCount == 1)
        #expect(queue.acceptedSeconds == confirmed.seconds)
        #expect(queue.lastSuccess?.date == date)
        #expect(queue.lastSuccess?.title == confirmed.track.title)
    }

    @Test func onlyPreDeliveryTransportErrorsAreRetryable() {
        #expect(ListeningSubmissionResult.transportFailure(URLError(.notConnectedToInternet)) == .retryable)
        #expect(ListeningSubmissionResult.transportFailure(URLError(.cannotFindHost)) == .retryable)
        #expect(ListeningSubmissionResult.transportFailure(URLError(.timedOut)) == .uncertain)
        #expect(ListeningSubmissionResult.transportFailure(URLError(.networkConnectionLost)) == .uncertain)
        #expect(ListeningSubmissionResult.transportFailure(URLError(.cancelled)) == .uncertain)
    }

#if os(iOS)
    @Test func offlineOwnerRequiresMatchingCredentialAndValidAccountID() {
        #expect(AccountStore.boundListeningAccountID("123:tokenDigest", tokenDigest: "tokenDigest") == 123)
        #expect(AccountStore.boundListeningAccountID("123:otherDigest", tokenDigest: "tokenDigest") == nil)
        #expect(AccountStore.boundListeningAccountID("0:tokenDigest", tokenDigest: "tokenDigest") == nil)
    }
#endif

    @Test func fmHistoryDeDuplicatesTracksAcrossBatchesUntilSessionEnds() {
        var history = PersonalFMTrackHistory()
        let first = makeTrack(11)
        let alias = first.withSource("163")
        let second = makeTrack(12, source: "wy")
        #expect(history.unseen([first, alias]).map(\.id) == [11])
        #expect(history.unseen([alias, second, second]).map(\.id) == [12])
        #expect(history.unseen([first, second]).isEmpty)
        var nextSession = PersonalFMTrackHistory()
        #expect(nextSession.unseen([first]).map(\.id) == [11])
    }

    private func makeEvent() -> ListeningSyncEvent {
        ListeningSyncEvent(id: UUID(), track: ListeningTrackIdentity(track: makeTrack(1)),
                           sourceID: 0, seconds: 42)
    }

    private func makeTrack(_ id: Int, title: String = "Song", artists: [String] = ["One"],
                           duration: Int = 180_000, source: String? = nil, album: String = "Album") -> Track {
        Track(id: id, name: title, artists: artists.enumerated().map { index, name in
            ArtistRef(id: index + 1, name: name)
        }, album: AlbumRef(id: 0, name: album, picUrl: nil), durationMS: duration, source: source)
    }
}

#if os(iOS)
@MainActor @Test func restoreIsRepeatableAndDiagnosticsExcludeUserContent() throws {
    let suite = "restore-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let absent = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    let key = "moumusic.localPlaylists.v1"
    let saved = LocalPlaylist(name: "private-playlist")
    defaults.set(try JSONEncoder().encode([saved]), forKey: key)
    defaults.set("lossless", forKey: "settings.audioQuality")
    let data = try LibraryBackup.export(defaults: defaults, sourcesURL: absent,
                                        downloadsURL: absent, collectionsURL: absent)
    let local = LocalPlaylist(name: "local")
    defaults.set(try JSONEncoder().encode([local]), forKey: key)
    defaults.set("standard", forKey: "settings.audioQuality")
    let backup = try LibraryRestore.Contents(data)
    try backup.merge(defaults: defaults, sourcesURL: absent)
    try backup.merge(defaults: defaults, sourcesURL: absent)
    let store = LocalPlaylistStore(defaults: defaults)
    #expect(store.playlists.map(\.id) == [local.id, saved.id])
    #expect(defaults.string(forKey: "settings.audioQuality") == "lossless")
    #expect(throws: LibraryRestore.Failure.self) { try LibraryRestore(data: Data("{}".utf8)) }
    for _ in 0..<55 { PlaybackDiagnostics.record(.mediaFailed, defaults: defaults) }
    let report = try PlaybackDiagnostics.export(defaults: defaults)
    let json = try #require(JSONSerialization.jsonObject(with: report) as? [String: Any])
    #expect((json["events"] as? [String])?.count == 50)
    #expect(!String(decoding: report, as: UTF8.self).contains("private-playlist"))
}

@Test func libraryBackupIncludesLocalDataAndPreferencesWithoutCredentials() throws {
    let suite = "iMusic-backup-tests-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let playlistData = Data(#"[{"name":"My Playlist"}]"#.utf8)
    defaults.set("lossless", forKey: "settings.audioQuality")
    defaults.set(playlistData, forKey: "moumusic.localPlaylists.v1")
    defaults.set(["synth-pop"], forKey: "moumusic.searchHistory.v1")
    defaults.set("https://sync.example", forKey: "imusic.lxSync.endpoint")
    defaults.set("secret-cookie", forKey: "MUSIC_U")

    let sourcesURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(suite).json")
    try Data(#"[{"id":"source-1","script":"// LX script"}]"#.utf8).write(to: sourcesURL)
    defer { try? FileManager.default.removeItem(at: sourcesURL) }
    let absentURL = sourcesURL.appendingPathExtension("absent")
    let data = try LibraryBackup.export(defaults: defaults, sourcesURL: sourcesURL,
                                        downloadsURL: absentURL, collectionsURL: absentURL)
    let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let preferences = try #require(json["preferences"] as? [String: Any])

    #expect((json["playlists"] as? [[String: String]])?.first?["name"] == "My Playlist")
    #expect(json["searchHistory"] as? [String] == ["synth-pop"])
    #expect(preferences["settings.audioQuality"] as? String == "lossless")
    #expect(json["lxSyncEndpoint"] as? String == "https://sync.example")
    #expect((json["lxSources"] as? [[String: String]])?.first?["script"] == "// LX script")
    #expect(!String(decoding: data, as: UTF8.self).contains("secret-cookie"))
    defaults.set(Data([1, 2]), forKey: "settings.volume")
    #expect(throws: CocoaError.self) {
        try LibraryBackup.export(defaults: defaults, sourcesURL: sourcesURL,
                                 downloadsURL: absentURL, collectionsURL: absentURL)
    }
}
#endif
