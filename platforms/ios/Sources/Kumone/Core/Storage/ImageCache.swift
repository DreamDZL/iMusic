import CryptoKit
import Foundation
import SwiftUI

/// Two-tier (memory + disk) image cache with in-flight request coalescing.
actor ImageCache {
    static let shared = ImageCache()

    private nonisolated(unsafe) let memory = NSCache<NSString, PlatformImage>()
    private let diskURL: URL
    private var inflight: [String: Task<PlatformImage?, Never>] = [:]

    private var revision = 0
    private var writesSincePruning = 0

    private init() {
        memory.countLimit = 300
        memory.totalCostLimit = 64 * 1024 * 1024
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        diskURL = caches.appendingPathComponent("im.missuo.Kumone/images", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskURL, withIntermediateDirectories: true)
    }

    private func files() throws -> [(url: URL, size: Int, modified: Date)] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        return try FileManager.default.contentsOfDirectory(at: diskURL, includingPropertiesForKeys: Array(keys))
            .compactMap { url in
                guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { return nil }
                return (url, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
            }
    }

    func size() throws -> Int64 {
        try files().reduce(0) { $0 + Int64($1.size) }
    }

    func clear() throws {
        revision &+= 1
        inflight.values.forEach { $0.cancel() }
        inflight.removeAll()
        memory.removeAllObjects()
        for file in try files() { try FileManager.default.removeItem(at: file.url) }
    }

    private func prune() {
        guard let entries = try? files() else { return }
        var retained = 0
        let oldest = Date.now.addingTimeInterval(-30 * 86_400)
        for entry in entries.sorted(by: { $0.modified > $1.modified }) {
            if entry.modified < oldest || retained + entry.size > 256 * 1024 * 1024 {
                try? FileManager.default.removeItem(at: entry.url)
            } else {
                retained += entry.size
            }
        }
    }

    func image(for url: URL) async -> PlatformImage? {
        let key = Self.cacheKey(for: url)
        if let cached = memory.object(forKey: key as NSString) {
            return cached
        }
        if let existing = inflight[key] {
            return await existing.value
        }
        let requestRevision = revision
        let task = Task<PlatformImage?, Never> { [diskURL] in
            let fileURL = diskURL.appendingPathComponent(key)
            if let data = try? Data(contentsOf: fileURL), let image = PlatformImage(data: data) {
                return image
            }
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
                  !Task.isCancelled, self.revision == requestRevision,
                  let image = PlatformImage(data: data) else { return nil }
            try? data.write(to: fileURL, options: .atomic)
            if self.writesSincePruning == 0 { self.prune() }
            self.writesSincePruning = (self.writesSincePruning + 1) % 32
            return image
        }
        inflight[key] = task
        let result = await task.value
        guard requestRevision == revision else { return nil }
        inflight[key] = nil
        if let result {
            let width = result.size.width
            let height = result.size.height
            memory.setObject(result, forKey: key as NSString,
                             cost: Int(width * height * 4))
        }
        return result
    }

    /// Synchronous in-memory lookup — safe off the actor (`NSCache` is
    /// thread-safe). Returns nil unless the image is resident in memory; use
    /// `image(for:)` for disk/network loads.
    nonisolated func cachedImage(for url: URL) -> PlatformImage? {
        memory.object(forKey: Self.cacheKey(for: url) as NSString)
    }

    private static func cacheKey(for url: URL) -> String {
        let digest = Insecure.MD5.hash(data: Data(url.absoluteString.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// AsyncImage replacement backed by `ImageCache`, with a crossfade reveal.
struct CachedAsyncImage<Placeholder: View>: View {
    let url: URL?
    var animated: Bool = true
    let preservesArtwork: Bool
    @ViewBuilder var placeholder: () -> Placeholder

    @State private var image: PlatformImage?
    @State private var loadedURL: URL?

    init(url: URL?, animated: Bool = true, preservesArtwork: Bool = false,
         @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.url = url
        self.animated = animated
        self.preservesArtwork = preservesArtwork
        self.placeholder = placeholder
        // Seed from the in-memory cache so a re-created view (for example the
        // iOS 26 tab accessory after a tab switch) shows artwork immediately.
        let seeded = url.flatMap { ImageCache.shared.cachedImage(for: $0) }
        _image = State(initialValue: seeded)
        _loadedURL = State(initialValue: seeded == nil ? nil : url)
    }

    var body: some View {
        ZStack {
            placeholder()
            if let image {
                Group {
                    if preservesArtwork {
                        GeometryReader { geometry in
                            let size = geometry.size
                            ZStack {
                                Image(platformImage: image).resizable().scaledToFill()
                                    .frame(width: size.width, height: size.height)
                                    .blur(radius: 24, opaque: true)
                                    .overlay(.black.opacity(0.18))
                                Image(platformImage: image).resizable().scaledToFit()
                                    .frame(width: size.width, height: size.height)
                            }
                            .clipped()
                        }
                    } else {
                        Image(platformImage: image).resizable().scaledToFill()
                    }
                }
                .transition(animated ? .opacity.animation(.easeIn(duration: 0.22)) : .identity)
            }
        }
        .task(id: url) {
            guard let url else {
                image = nil
                loadedURL = nil
                return
            }
            guard url != loadedURL else { return }
            // Synchronous memory hit first — no actor hop, no placeholder frame.
            if let memoryHit = ImageCache.shared.cachedImage(for: url) {
                image = memoryHit
                loadedURL = url
                return
            }
            if let cached = await ImageCache.shared.image(for: url) {
                guard !Task.isCancelled else { return }
                image = cached
                loadedURL = url
            }
        }
    }
}

extension CachedAsyncImage where Placeholder == AnyView {
    /// Default placeholder: a quiet neutral fill with a music note.
    init(url: URL?, animated: Bool = true, preservesArtwork: Bool = false) {
        self.init(url: url, animated: animated, preservesArtwork: preservesArtwork) {
            AnyView(
                ZStack {
                    Rectangle().fill(.quaternary.opacity(0.5))
                    Image(systemName: "music.note")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.quaternary)
                }
            )
        }
    }
}
