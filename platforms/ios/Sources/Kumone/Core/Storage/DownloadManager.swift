#if os(iOS)
import AVFoundation
import Combine
import Foundation
import Observation

/// Downloads audio through the configured playback provider. Official APIs
/// report the returned tier; LX User API sources only accept a requested tier.
@MainActor
final class DownloadManager: NSObject, ObservableObject {
    struct Record: Codable, Identifiable, Hashable {
        let id: String
        let track: Track
        let quality: String
        let qualityVerified: Bool?
        let fileName: String
        let createdAt: Date

        var fileURL: URL { DownloadManager.downloadDirectory.appendingPathComponent(fileName) }
    }

    @Observable final class TransferProgress {
        private(set) var percent: Int?

        func update(_ fraction: Double?) {
            let next = fraction.map { Int($0 * 100) }
            if percent != next { percent = next }
        }
    }

    struct ActiveDownload: Identifiable {
        let id: String
        let track: Track
        let requestedQuality: AudioQuality
        let showsResultToast: Bool
        let progress = TransferProgress()
        var isQueued = true
    }

    struct Batch: Codable, Identifiable {
        let id: String
        let title: String
        let coverURL: String?
        let trackKeys: [String]
        var keys: Set<String> { Set(trackKeys) }

        func progress(saved: Set<String>, active: Set<String>, failed: Set<String>)
            -> (completed: Int, active: Int, failed: Int, incomplete: Int) {
            let membership = keys
            let completed = membership.intersection(saved)
            let remaining = membership.subtracting(completed)
            let pending = remaining.intersection(active)
            let failures = remaining.subtracting(pending).intersection(failed)
            return (completed.count, pending.count, failures.count,
                    membership.count - completed.count - pending.count - failures.count)
        }
    }

    struct FailedDownload: Identifiable {
        let id: String
        let track: Track
        let quality: AudioQuality
        let message: String
    }

    struct Collections: Codable {
        var playlists: [Batch]
        var singles: Set<String>

        func includesAsSingle(_ id: String, grouped: Set<String>) -> Bool {
            singles.contains(id) || !grouped.contains(id)
        }

        func exclusiveKeys(of batch: Batch) -> Set<String> {
            let shared = playlists.filter { $0.id != batch.id }.flatMap(\.trackKeys)
            return batch.keys.subtracting(singles).subtracting(shared)
        }
    }

    static let shared = DownloadManager()
    nonisolated static let maximumFileSize: Int64 = 400 * 1024 * 1024

    @Published private(set) var records: [Record] = []
    @Published private(set) var activeDownloads: [String: ActiveDownload] = [:]

    @Published private(set) var failedDownloads: [String: FailedDownload] = [:]

    @Published private(set) var batches: [Batch] = []
    @Published private(set) var singleKeys: Set<String> = []

    private(set) var singleRecords: [Record] = []
    private(set) var savedKeys = Set<String>()
    private var byKey: [String: Record] = [:]

    private func indexRecords() {
        byKey = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        savedKeys = Set(byKey.keys)
        let grouped = Set(batches.flatMap(\.trackKeys))
        singleRecords = records.filter { singleKeys.contains($0.id) || !grouped.contains($0.id) }
    }

    struct Job: Codable {
        let track: Track
        let quality: String
        var failure: String?
    }
    private var jobs: [String: Job] = [:]
    private var batchTracks: [String: Track] = [:]
    private static var queueURL: URL { applicationDirectory.appendingPathComponent("download-queue-v1.json") }
    struct QueueSnapshot: Codable {
        let jobs: [Job]
        let batchTracks: [String: Track]

        func remaining(saved: Set<String>) -> [Job] {
            var seen = saved
            return jobs.filter { seen.insert($0.track.playbackKey).inserted }
        }
    }

    private var pendingSave: Task<Void, Never>?

    private func checkpointFailure() {
        guard pendingSave == nil else { return }
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.pendingSave = nil
            self?.persistQueue()
        }
    }

    @discardableResult private func persistQueue(excluding removed: Set<String> = []) -> Bool {
        let running = tasks.keys.sorted() + pendingKeys
        let ordered = (running + failedDownloads.keys.sorted()).filter { !removed.contains($0) }.compactMap { jobs[$0] }
        do {
            let snapshot = QueueSnapshot(jobs: ordered, batchTracks: batchTracks)
            try JSONEncoder().encode(snapshot).write(to: Self.queueURL, options: .atomic)
            pendingSave?.cancel()
            pendingSave = nil
            return true
        } catch {
            ToastCenter.shared.show("无法保存下载队列，请检查可用空间")
            return false
        }
    }

    private func restoreQueue() {
        guard FileManager.default.fileExists(atPath: Self.queueURL.path) else { return }
        do {
            let saved = try JSONDecoder().decode(QueueSnapshot.self, from: Data(contentsOf: Self.queueURL))
            batchTracks = saved.batchTracks
            for job in saved.remaining(saved: savedKeys) {
                let key = job.track.playbackKey
                let quality = AudioQuality(rawValue: job.quality) ?? .standard
                if let failure = job.failure {
                    jobs[key] = job
                    failedDownloads[key] = FailedDownload(id: key, track: job.track, quality: quality, message: failure)
                } else {
                    enqueue(job.track, quality: quality, showsResultToast: false)
                }
            }
            startPendingDownloads()
        } catch { ToastCenter.shared.show("下载队列读取失败，请重新选择歌单补全") }
    }

    private var pendingKeys: [String] = []
    private static let simultaneousDownloads = 3
    private var transferTasks: [String: URLSessionDownloadTask] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]
    private var continuations: [Int: CheckedContinuation<(URL, URLResponse), Error>] = [:]
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60 * 60
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    private nonisolated static var applicationDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Moumusic", isDirectory: true)
    }

    nonisolated static var downloadDirectory: URL {
        applicationDirectory.appendingPathComponent("Downloads", isDirectory: true)
    }

    nonisolated static var manifestURL: URL {
        applicationDirectory.appendingPathComponent("downloads.json")
    }

    nonisolated static var collectionsURL: URL {
        applicationDirectory.appendingPathComponent("download-collections.json")
    }

    private override init() {
        super.init()
        if IOSUITestMode.isEnabled {
            if ProcessInfo.processInfo.arguments.contains("-imusic-ui-download-fixture") {
                records = (1...200).map { index in
                    let track = Track(id: index, name: "离线测试歌曲 \(index)", artists: [ArtistRef(id: 1, name: "测试歌手")],
                                      album: AlbumRef(id: 1, name: "测试专辑", picUrl: nil), durationMS: 180_000, source: "wy")
                    return Record(id: track.playbackKey, track: track, quality: "320k", qualityVerified: true,
                                  fileName: "fixture-\(index)", createdAt: .now)
                }
                batches = [Batch(id: "fixture", title: "离线测试歌单", coverURL: nil, trackKeys: records.map(\.id))]
                indexRecords()
            }
            return
        }
        try? FileManager.default.createDirectory(at: Self.downloadDirectory,
                                                 withIntermediateDirectories: true)
        load()
        if let data = try? Data(contentsOf: Self.collectionsURL),
           let collections = try? JSONDecoder().decode(Collections.self, from: data) {
            batches = collections.playlists.filter { !$0.trackKeys.isEmpty }
            singleKeys = collections.singles
        } else {
            // Downloads from builds without collection metadata remain in Singles.
            singleKeys = Set(records.map(\.id))
        }
        indexRecords()
        restoreQueue()
    }

    func record(for track: Track) -> Record? {
        let key = track.normalizedForLXPlayback().playbackKey
        guard let item = byKey[key], FileManager.default.fileExists(atPath: item.fileURL.path) else { return nil }
        return item
    }

    func isDownloading(_ track: Track) -> Bool {
        activeDownloads[track.normalizedForLXPlayback().playbackKey] != nil
    }

    func download(_ track: Track, quality: AudioQuality? = nil) {
        let normalized = track.normalizedForLXPlayback()
        let keys = singleKeys.union([normalized.playbackKey])
        guard saveCollections(batches, singles: keys) else { return }
        queueTrack(normalized, quality: quality ?? SettingsManager.shared.audioQuality)
    }

    func retry(_ item: FailedDownload) {
        queueTrack(item.track, quality: item.quality)
    }

    func retryAll() {
        for item in Array(failedDownloads.values) {
            enqueue(item.track, quality: item.quality, showsResultToast: false)
        }
        persistQueue()
        startPendingDownloads()
    }

    func complete(_ batch: Batch) {
        let candidates = LocalPlaylistStore.shared.playlists.flatMap(\.tracks)
        let fallback = Dictionary(candidates.map { ($0.playbackKey, $0) }, uniquingKeysWith: { first, _ in first })
        var missing = 0
        for key in batch.trackKeys where !savedKeys.contains(key) && activeDownloads[key] == nil {
            guard let track = batchTracks[key] ?? failedDownloads[key]?.track ?? fallback[key] else {
                missing += 1
                continue
            }
            enqueue(track, quality: failedDownloads[key]?.quality ?? SettingsManager.shared.audioQuality, showsResultToast: false)
        }
        if missing > 0 { ToastCenter.shared.show("有 \(missing) 首缺少歌曲信息，请从原歌单重新下载") }
        persistQueue()
        startPendingDownloads()
    }

    private func queueTrack(_ track: Track, quality: AudioQuality) {
        guard record(for: track) == nil else {
            ToastCenter.shared.show("歌曲已经下载")
            return
        }
        guard enqueue(track, quality: quality) else { return }
        persistQueue()
        ToastCenter.shared.show("已加入下载队列")
        startPendingDownloads()
    }

    @discardableResult
    private func enqueue(_ track: Track, quality: AudioQuality, showsResultToast: Bool = true) -> Bool {
        let key = track.playbackKey
        guard activeDownloads[key] == nil else { return false }
        jobs[key] = Job(track: track, quality: quality.rawValue)
        failedDownloads[key] = nil
        activeDownloads[key] = ActiveDownload(id: key, track: track, requestedQuality: quality,
                                              showsResultToast: showsResultToast)
        pendingKeys.append(key)
        return true
    }

    private func startPendingDownloads() {
        while tasks.count < Self.simultaneousDownloads, !pendingKeys.isEmpty {
            let key = pendingKeys.removeFirst()
            guard let item = activeDownloads[key] else { continue }
            activeDownloads[key]?.isQueued = false
            start(item)
        }
    }

    private func start(_ item: ActiveDownload) {
        let key = item.id
        let normalized = item.track
        let requestedQuality = item.requestedQuality
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                self.activeDownloads[key] = nil
                self.transferTasks[key] = nil
                self.tasks[key] = nil
                if self.failedDownloads[key] == nil { self.jobs[key] = nil }
                // Successful jobs already have an atomic manifest entry. On restart
                // remaining(saved:) skips them without rewriting a large queue per song.
                if self.activeDownloads.isEmpty { self.persistQueue() }
                else if self.failedDownloads[key] != nil { self.checkpointFailure() }
                self.startPendingDownloads()
            }
            do {
                try Task.checkCancellation()
                let resolved = try await LXUserAPIService.shared.resolveDownloadMusicURL(
                    for: normalized, quality: requestedQuality.rawValue)
                try Task.checkCancellation()
                let (temporaryURL, response) = try await self.downloadFile(from: resolved.url, key: key)
                defer { try? FileManager.default.removeItem(at: temporaryURL) }
                try Task.checkCancellation()
                let bytes = try temporaryURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                try Self.validate(response: response, bytes: Int64(bytes))

                try FileManager.default.createDirectory(at: Self.downloadDirectory,
                                                         withIntermediateDirectories: true)
                let ext = Self.fileExtension(for: response, fallback: resolved.url)
                let fileName = "\(UUID().uuidString).\(ext)"
                let destination = Self.downloadDirectory.appendingPathComponent(fileName)
                try FileManager.default.moveItem(at: temporaryURL, to: destination)
                do {
                    let asset = AVURLAsset(url: destination)
                    let audioTracks = try await asset.loadTracks(withMediaType: .audio)
                    guard try await asset.load(.isPlayable), !audioTracks.isEmpty else {
                        throw DownloadError.invalidAudio
                    }
                    let length = try await asset.load(.duration).seconds
                    guard Self.isCompleteAudio(length: length, expected: normalized.duration) else {
                        throw DownloadError.invalidAudio
                    }
                    try Task.checkCancellation()
                    let record = Record(id: key, track: normalized, quality: resolved.quality,
                                        qualityVerified: resolved.qualityIsVerified,
                                        fileName: fileName, createdAt: Date())
                    let updated = [record] + records.filter { $0.id != key }
                    try save(updated)
                    records = updated
                    indexRecords()
                } catch {
                    try? FileManager.default.removeItem(at: destination)
                    throw error
                }
                if item.showsResultToast { ToastCenter.shared.show("已下载 \(normalized.name)") }
            } catch {
                guard !Task.isCancelled else { return }
                let message: String
                if error is CancellationError {
                    message = "音源配置已更改，请重试"
                } else if let downloadError = error as? DownloadError {
                    message = downloadError.localizedDescription
                } else {
                    message = "无法下载，请检查音源、网络及可用空间"
                }
                PlaybackDiagnostics.record(.downloadFailed)
                jobs[key]?.failure = message
                failedDownloads[key] = FailedDownload(id: key, track: normalized,
                                                     quality: requestedQuality, message: message)
                if item.showsResultToast { ToastCenter.shared.show(message) }
            }
        }
        tasks[key] = task
    }

    func downloadBatch(_ tracks: [Track], id: String, title: String, coverURL: String?) {
        let tracks = tracks.map { $0.normalizedForLXPlayback() }
        var seen = Set<String>()
        let trackKeys = tracks.map(\.playbackKey).filter { seen.insert($0).inserted }
        guard !trackKeys.isEmpty else { return }
        var updated = batches
        let batch = Batch(id: id, title: title, coverURL: coverURL, trackKeys: trackKeys)
        if let index = updated.firstIndex(where: { $0.id == id }) {
            updated[index] = batch
        } else {
            updated.insert(batch, at: 0)
        }

        guard saveCollections(updated, singles: singleKeys) else { return }
        let membership = Set(updated.flatMap(\.trackKeys))
        batchTracks = batchTracks.filter { membership.contains($0.key) }
        for track in tracks { batchTracks[track.playbackKey] = track }

        let saved = Set(records.filter { FileManager.default.fileExists(atPath: $0.fileURL.path) }.map(\.id))
        let quality = SettingsManager.shared.audioQuality
        for track in tracks where !saved.contains(track.playbackKey) {
            enqueue(track, quality: quality, showsResultToast: false)
        }
        persistQueue()
        ToastCenter.shared.show(batch.keys.isSubset(of: saved) ? "歌单已可离线播放" : "已加入歌单下载队列")
        startPendingDownloads()
    }

    func records(for batch: Batch) -> [Record] {
        return batch.trackKeys.compactMap { byKey[$0] }
    }

    private func saveCollections(_ playlists: [Batch], singles: Set<String>) -> Bool {
        do {
            let data = try JSONEncoder().encode(Collections(playlists: playlists, singles: singles))
            try data.write(to: Self.collectionsURL, options: .atomic)
            batches = playlists
            singleKeys = singles
            indexRecords()
            return true
        } catch {
            ToastCenter.shared.show("无法保存下载列表，请检查可用空间")
            return false
        }
    }

    func availableQualities(for track: Track) async -> [AudioQuality] {
        let normalized = track.normalizedForLXPlayback()
        let names = Set(await LXUserAPIService.shared.availableQualityNames(for: normalized))
        var seenTypes = Set<String>()
        let result = AudioQuality.allCases.filter {
            names.contains($0.lxType) && seenTypes.insert($0.lxType).inserted
        }
        return result.isEmpty ? [.standard] : result
    }

    func cancel(_ download: ActiveDownload) {
        jobs[download.id] = nil
        if let task = tasks[download.id] {
            task.cancel()
        } else {
            pendingKeys.removeAll { $0 == download.id }
            activeDownloads[download.id] = nil
        }
        persistQueue()
    }

    func dismissFailure(_ download: FailedDownload) {
        failedDownloads[download.id] = nil
        jobs[download.id] = nil
        persistQueue()
    }

    func delete(_ record: Record) {
        guard !IOSUITestMode.isEnabled, records.contains(record), persistQueue(),
              removeFiles(keys: [record.id]) else { return }
        if singleKeys.contains(record.id) {
            _ = saveCollections(batches, singles: singleKeys.subtracting([record.id]))
        }
    }

    @discardableResult func deleteBatch(id: String) -> Bool {
        guard let batch = batches.first(where: { $0.id == id }) else { return false }
        let remaining = batches.filter { $0.id != id }
        let keys = Collections(playlists: batches, singles: singleKeys).exclusiveKeys(of: batch)
        if IOSUITestMode.isEnabled {
            batches = remaining
            records.removeAll { keys.contains($0.id) }
            indexRecords()
            return true
        }
        // Commit cancellations before deleting files so a restart cannot requeue them.
        guard persistQueue(excluding: keys) else { return false }
        pendingKeys.removeAll { keys.contains($0) }
        for key in keys {
            tasks[key]?.cancel()
            if tasks[key] == nil { activeDownloads[key] = nil }
            jobs[key] = nil
            failedDownloads[key] = nil
        }
        guard removeFiles(keys: keys), saveCollections(remaining, singles: singleKeys) else { return false }
        let grouped = Set(remaining.flatMap(\.trackKeys))
        batchTracks = batchTracks.filter { grouped.contains($0.key) }
        persistQueue()
        return true
    }

    private func removeFiles(keys: Set<String>) -> Bool {
        let updated = records.filter { !keys.contains($0.id) }
        guard updated.count != records.count else { return true }
        let files = records.filter { keys.contains($0.id) }.map(\.fileURL)
        do {
            try Self.stageRemoval(files) { try save(updated) }
            records = updated
            indexRecords()
            return true
        } catch {
            ToastCenter.shared.show("无法更新下载记录，请重试")
            return false
        }
    }

    static func stageRemoval(_ files: [URL], commit: () throws -> Void) throws {
        let manager = FileManager.default
        var staged: [URL] = []
        do {
            for file in files where manager.fileExists(atPath: file.path) {
                let temporary = file.appendingPathExtension("removing")
                try manager.moveItem(at: file, to: temporary)
                staged.append(temporary)
            }
            try commit()
        } catch {
            for file in staged { try? manager.moveItem(at: file, to: file.deletingPathExtension()) }
            throw error
        }
        // recoverDeletions retries leftover files on launch after a committed removal.
        for file in staged {
            try? manager.removeItem(at: file)
        }
    }

    private func downloadFile(from url: URL, key: String) async throws -> (URL, URLResponse) {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                let task = session.downloadTask(with: url)
                task.taskDescription = key
                transferTasks[key] = task
                continuations[task.taskIdentifier] = continuation
                task.resume()
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.tasks[key]?.isCancelled == true else { return }
                self.transferTasks[key]?.cancel()
            }
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.manifestURL),
              let stored = try? JSONDecoder().decode([Record].self, from: data) else { return }
        do { try Self.recoverDeletions(in: Self.downloadDirectory, retained: Set(stored.map(\.fileName))) }
        catch { ToastCenter.shared.show("部分下载文件恢复失败，请检查可用空间并重启") }
        records = stored.filter {
            !$0.fileName.isEmpty && !$0.fileName.contains("/") && $0.fileName != "." && $0.fileName != ".."
                && FileManager.default.fileExists(atPath: $0.fileURL.path)
        }
    }

    nonisolated static func recoverDeletions(in directory: URL, retained: Set<String>) throws {
        let manager = FileManager.default
        let files = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for staged in files where staged.pathExtension == "removing" {
            let original = staged.deletingPathExtension()
            if retained.contains(original.lastPathComponent) {
                try manager.moveItem(at: staged, to: original)
            } else {
                try manager.removeItem(at: staged)
            }
        }
    }

    private func save(_ records: [Record]) throws {
        let data = try JSONEncoder().encode(records)
        try data.write(to: Self.manifestURL, options: .atomic)
    }

    nonisolated static func validate(response: URLResponse, bytes: Int64) throws {
        guard let http = response as? HTTPURLResponse else { throw DownloadError.invalidAudio }
        guard http.statusCode == 200 else { throw DownloadError.http(http.statusCode) }
        guard bytes > 0 else { throw DownloadError.invalidAudio }
        guard bytes <= maximumFileSize else { throw DownloadError.fileTooLarge }
        let mime = http.mimeType?.lowercased() ?? ""
        guard !mime.hasPrefix("text/"), !mime.contains("json"), !mime.contains("mpegurl") else {
            throw DownloadError.invalidAudio
        }
    }

    nonisolated static func isCompleteAudio(length: TimeInterval, expected: TimeInterval) -> Bool {
        guard length.isFinite, length > 0 else { return false }
        return expected <= 0 || length >= expected - max(10, expected * 0.2)
    }

    nonisolated static func fileExtension(for response: URLResponse, fallback: URL) -> String {
        switch response.mimeType?.lowercased() {
        case "audio/mp4", "audio/x-m4a", "video/mp4": return "m4a"
        case "audio/mpeg", "audio/mp3": return "mp3"
        case "audio/flac", "audio/x-flac": return "flac"
        case "audio/wav", "audio/x-wav", "audio/vnd.wave": return "wav"
        case "audio/aac": return "aac"
        case "audio/ogg", "application/ogg": return "ogg"
        default:
            let supported = ["mp3", "m4a", "flac", "wav", "aac", "ogg", "opus", "mp4", "caf"]
            return [response.url, fallback].compactMap { $0?.pathExtension.lowercased() }
                .first(where: supported.contains) ?? "m4a"
        }
    }

    private enum DownloadError: LocalizedError {
        case http(Int)
        case temporaryFile
        case invalidAudio
        case fileTooLarge

        var errorDescription: String? {
            switch self {
            case .http(let status): return "下载服务器返回 HTTP \(status)"
            case .temporaryFile: return "无法保存下载文件"
            case .invalidAudio: return "音源未返回可离线播放的完整音频"
            case .fileTooLarge: return "歌曲文件超过 400 MB"
            }
        }
    }
}

extension DownloadManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didWriteData bytesWritten: Int64,
                                totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let key = downloadTask.taskDescription else { return }
        if totalBytesWritten > Self.maximumFileSize || totalBytesExpectedToWrite > Self.maximumFileSize {
            downloadTask.cancel()
            Task { @MainActor [weak self] in
                self?.continuations.removeValue(forKey: downloadTask.taskIdentifier)?.resume(throwing: DownloadError.fileTooLarge)
            }
            return
        }
        let fraction = totalBytesExpectedToWrite > 0
            ? min(max(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 0), 1)
            : nil
        Task { @MainActor [weak self] in
            guard let self, self.transferTasks[key] === downloadTask,
                  let item = self.activeDownloads[key] else { return }
            item.progress.update(fraction)
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        // URLSession deletes its temporary file after this callback returns.
        // Move it to a stable staging path before resuming the continuation.
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("Moumusic-\(UUID().uuidString).download")
        let moved = (try? {
            try FileManager.default.moveItem(at: location, to: destination)
            return true
        }()) ?? false
        Task { @MainActor [weak self] in
            guard let self, let continuation = self.continuations.removeValue(forKey: downloadTask.taskIdentifier) else {
                if moved { try? FileManager.default.removeItem(at: destination) }
                return
            }
            if moved {
                let response = downloadTask.response ?? URLResponse(
                    url: downloadTask.currentRequest?.url ?? URL(string: "about:blank")!,
                    mimeType: nil, expectedContentLength: 0, textEncodingName: nil)
                continuation.resume(returning: (destination, response))
            } else {
                continuation.resume(throwing: DownloadError.temporaryFile)
            }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
                                willPerformHTTPRedirection response: HTTPURLResponse,
                                newRequest request: URLRequest,
                                completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard let url = request.url, let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), url.host?.isEmpty == false,
              url.user == nil, url.password == nil else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
                                didCompleteWithError error: Error?) {
        guard let error else { return }
        Task { @MainActor [weak self] in
            self?.continuations.removeValue(forKey: task.taskIdentifier)?.resume(throwing: error)
        }
    }
}
#endif
