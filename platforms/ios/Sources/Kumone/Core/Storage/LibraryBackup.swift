#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

enum LibraryBackup {
    static let preferences = [
            "settings.audioQuality", "settings.playbackSourceMode", "settings.appearance",
            "settings.showLyricsTranslation", "settings.showLyricsRomaji", "settings.lyricsAnnotation",
            "settings.lyricsDisplayStyle", "settings.volume", "settings.fmMode", "settings.enableUnblock",
            "settings.autoCheckUpdates", "settings.homeRecommendationMode",
            "settings.homeRecommendationPlatform", "settings.sourcePlatformFallback",
            "player.repeat", "player.shuffle", "player.volume", "player.playbackRate"
        ]
    static let equalizer = [
            "moumusic.equalizer.enabled", "moumusic.equalizer.bandGains", "moumusic.equalizer.preset",
            "moumusic.equalizer.customPresetName", "moumusic.equalizer.preampGain"
        ]
    static func export(defaults: UserDefaults = .standard, now: Date = .now,
                       sourcesURL: URL = LXSourceStore.fileURL,
                       downloadsURL: URL = DownloadManager.manifestURL,
                       collectionsURL: URL = DownloadManager.collectionsURL) throws -> Data {
        func values(for keys: [String]) -> [String: Any] {
            keys.reduce(into: [:]) { $0[$1] = defaults.object(forKey: $1) }
        }

        var document: [String: Any] = [
            "formatVersion": 1,
            "exportedAt": now.ISO8601Format(),
            "preferences": values(for: preferences),
            "listeningHistory": defaults.stringArray(forKey: "imusic.radioListeningHistory.v1") ?? [],
            "radioCompleted": defaults.stringArray(forKey: "imusic.radio.completed.v1") ?? [],
            "radioSkipped": defaults.stringArray(forKey: "imusic.radio.skipped.v1") ?? [],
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
        let data = try JSONSerialization.data(withJSONObject: document)
        try LibraryRestore.checkSize(data.count)
        return data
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

@MainActor final class BackupHistory: ObservableObject {
    static let shared = BackupHistory()
    static let directory = URL.applicationSupportDirectory.appendingPathComponent("LibraryBackups", isDirectory: true)
    @Published private(set) var files: [URL] = []
    @Published private(set) var error: String?
    private var pending: Task<Void, Never>?

    private init() {
        files = Self.snapshots(in: Self.directory)
    }

    nonisolated static func snapshots(in directory: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" && $0.lastPathComponent.hasPrefix("iMusic-") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    nonisolated static func save(_ data: Data, in directory: URL, now: Date = .now) throws -> [URL] {
        _ = try LibraryRestore(data: data)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stamp = Int64(now.timeIntervalSince1970 * 1000)
        let destination = directory.appendingPathComponent("iMusic-\(stamp).json")
        try data.write(to: destination, options: [.atomic, .completeFileProtection])
        let files = snapshots(in: directory)
        for file in files.dropFirst(3) { try FileManager.default.removeItem(at: file) }
        return Array(files.prefix(3))
    }

    func schedule(immediate: Bool = false) {
        guard !IOSUITestMode.isEnabled else { return }
        pending?.cancel()
        guard UserDefaults.standard.object(forKey: "imusic.autoBackup") as? Bool != false else { return }
        pending = Task {
            do {
                if !immediate { try await Task.sleep(for: .seconds(5)) }
                let directory = Self.directory
                let result = try await Self.capture(in: directory)
                try Task.checkCancellation()
                files = result
                error = nil
            } catch is CancellationError { return }
            catch {
                self.error = "自动备份失败：\(error.localizedDescription)"
                PlaybackDiagnostics.record(.backupFailed)
            }
        }
    }

    @concurrent private static func capture(in directory: URL) async throws -> [URL] {
        try Task.checkCancellation()
        let data = try LibraryBackup.export()
        try Task.checkCancellation()
        return try save(data, in: directory)
    }
}

struct LibraryBackupDocument: FileDocument {
    static let readableContentTypes = [UTType.json]
    let data: Data

    @concurrent static func prepare() async throws -> LibraryBackupDocument {
        try Task.checkCancellation()
        let data = try LibraryBackup.export()
        _ = try LibraryRestore(data: data)
        return LibraryBackupDocument(data: data)
    }

    init(data: Data) {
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
