#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

enum LibraryBackup {
    static func export(defaults: UserDefaults = .standard, now: Date = .now,
                       sourcesURL: URL = LXSourceStore.fileURL,
                       downloadsURL: URL = DownloadManager.manifestURL,
                       collectionsURL: URL = DownloadManager.collectionsURL) throws -> Data {
        // Allowlist app settings. Copying the defaults domain could expose legacy credentials.
        let preferences = [
            "settings.audioQuality", "settings.playbackSourceMode", "settings.appearance",
            "settings.showLyricsTranslation", "settings.showLyricsRomaji", "settings.lyricsAnnotation",
            "settings.lyricsDisplayStyle", "settings.volume", "settings.fmMode", "settings.enableUnblock",
            "settings.autoCheckUpdates", "settings.homeRecommendationMode",
            "settings.homeRecommendationPlatform", "settings.sourcePlatformFallback",
            "player.repeat", "player.shuffle", "player.volume", "player.playbackRate"
        ]
        let equalizer = [
            "moumusic.equalizer.enabled", "moumusic.equalizer.bandGains", "moumusic.equalizer.preset",
            "moumusic.equalizer.customPresetName", "moumusic.equalizer.preampGain"
        ]
        func values(for keys: [String]) -> [String: Any] {
            keys.reduce(into: [:]) { $0[$1] = defaults.object(forKey: $1) }
        }

        var document: [String: Any] = [
            "formatVersion": 1,
            "exportedAt": now.ISO8601Format(),
            "preferences": values(for: preferences),
            "listeningHistory": defaults.stringArray(forKey: "imusic.radioListeningHistory.v1") ?? [],
            "searchHistory": defaults.stringArray(forKey: "moumusic.searchHistory.v1") ?? [],
            "lxSourceSelection": values(for: ["lx.selectedSource", "lx.enabledSources"])
        ]
        let storedJSON = [
            "playlists": "moumusic.localPlaylists.v1",
            "favorites": "imusic.localFavorites.v1",
            "recentTracks": "imusic.recentTracks.v1",
            "lxSyncPlaylists": "imusic.lxSync.listData.v1"
        ]
        for (field, key) in storedJSON {
            document[field] = try decode(defaults.data(forKey: key))
        }
        var equalizerSettings = values(for: equalizer)
        equalizerSettings["customPresets"] = try decode(defaults.data(forKey: "moumusic.equalizer.customPresets"))
        document["equalizer"] = equalizerSettings
        if let endpoint = defaults.string(forKey: "imusic.lxSync.endpoint"),
           var address = URLComponents(string: endpoint),
           ["http", "https"].contains(address.scheme?.lowercased() ?? ""), address.host != nil {
            address.user = nil
            address.password = nil
            address.query = nil
            address.fragment = nil
            document["lxSyncEndpoint"] = address.string
        }
        document["lxSources"] = try read(sourcesURL)
        document["downloadManifest"] = try read(downloadsURL)
        document["downloadCollections"] = try read(collectionsURL)
        guard JSONSerialization.isValidJSONObject(document) else {
            throw CocoaError(.propertyListWriteInvalid, userInfo: [NSLocalizedDescriptionKey: "备份包含无法保存的配置值。"])
        }
        return try JSONSerialization.data(withJSONObject: document)
    }

    private static func decode(_ data: Data?) throws -> Any? {
        guard let data else { return nil }
        return try JSONSerialization.jsonObject(with: data)
    }

    private static func read(_ url: URL) throws -> Any? {
        do {
            return try decode(Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }
}

struct LibraryBackupDocument: FileDocument {
    static let readableContentTypes = [UTType.json]
    let data: Data

    @concurrent static func prepare() async throws -> LibraryBackupDocument {
        try Task.checkCancellation()
        return try LibraryBackupDocument(data: LibraryBackup.export())
    }

    private init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
#endif
