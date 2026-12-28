#if os(iOS)
import AVFoundation
import Network

enum LocalTransition: String, CaseIterable {
    case off, continuous, fade

    var title: String {
        switch self {
        case .off: return "关闭"
        case .continuous: return "提前准备"
        case .fade: return "交叉淡化 · 3 秒"
        }
    }

    func overlap(remaining: Double, duration: Double) -> Double? {
        guard self != .off, remaining.isFinite, remaining >= 0 else { return nil }
        if remaining == 0 { return 0 }
        guard self == .fade, duration >= 15, remaining <= 3 else { return nil }
        return remaining
    }

    static func gains(elapsed: Double, duration: Double) -> (outgoing: Float, incoming: Float) {
        let fraction = duration > 0 ? Float(min(1, max(0, elapsed / duration))) : 1
        return (1 - fraction, fraction)
    }
}

struct AudioRoute: Hashable {
    let script: String
    let platform: String
    let tier: String
}

/// A failed URL describes this recording and tier, not the user's entire script.
struct RouteAttempts {
    var excluded: Set<AudioRoute> = []
    var skippedLocal = false
    var preferredScript: String?
    var quality: AudioQuality?
    var recoveries = 0

    static func tier(best: String, ascending: [String], excluded: Set<AudioRoute>,
                     script: String, platform: String, retry: Bool) -> String? {
        let alternatives = [best] + ascending.prefix(while: { $0 != best }).reversed()
        let available = alternatives.filter {
            !excluded.contains(AudioRoute(script: script, platform: platform, tier: $0))
        }
        // On a second pass, a single supported tier is still worth a transient retry.
        return retry && available.count > 1 ? available[1] : available.first
    }

    mutating func fail(_ route: AudioRoute?, local: Bool) -> Bool {
        guard recoveries < 3 else { return false }
        if local {
            guard !skippedLocal else { return false }
            skippedLocal = true
        } else {
            guard let route, excluded.insert(route).inserted else { return false }
        }
        recoveries += 1
        return true
    }
}

@MainActor
final class PlaybackRoutes {
    private struct CacheKey: Equatable {
        let recording: String
        let revision: Int
        let quality: String
        let fallback: Bool
    }
    private var preparing: Task<Void, Never>?
    private var target: CacheKey?
    private var cached: LXUserAPIService.ResolvedURL?
    private var expiry: TimeInterval = 0
    private let monitor = NWPathMonitor()
    private(set) var offline = false
    private var expensive = true
    var onReconnect: (() -> Void)?
    private var cooldown: [AudioRoute: TimeInterval] = [:]
    private var failures: [AudioRoute: Int] = [:]
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                let wasOffline = self.offline
                self.offline = path.status != .satisfied
                self.expensive = path.isExpensive || path.isConstrained
                if self.expensive || self.offline { self.clear() }
                if wasOffline && !self.offline { self.onReconnect?() }
            }
        }
        monitor.start(queue: DispatchQueue(label: "imusic.route.connectivity"))
    }

    func failed(_ route: AudioRoute) {
        let count = min(5, failures[route, default: 0] + 1)
        failures[route] = count
        cooldown[route] = now + Double(count * 12)
        clear()
    }

    func succeeded(_ route: AudioRoute) {
        cooldown.removeValue(forKey: route)
        failures.removeValue(forKey: route)
    }

    var cooling: Set<AudioRoute> {
        Set(cooldown.filter { $0.value > now }.keys)
    }

    func clear() {
        preparing?.cancel()
        preparing = nil
        target = nil
        cached = nil
        expiry = 0
    }

    private func key(_ track: Track) -> CacheKey {
        CacheKey(recording: track.normalizedForLXPlayback().playbackKey,
                 revision: LXSourceStore.shared.configurationRevision,
                 quality: SettingsManager.shared.audioQuality.rawValue,
                 fallback: SettingsManager.shared.enableSourcePlatformFallback)
    }

    func prepare(_ next: Track?) {
        guard let next, !expensive, !offline,
              !UserDefaults.standard.bool(forKey: "imusic.disablePrefetch"),
              DownloadManager.shared.record(for: next) == nil else { clear(); return }
        let request = key(next)
        guard request != target || expiry < now else { return }
        clear()
        target = request
        expiry = now + 60
        preparing = Task { [weak self] in
            guard let self else { return }
            let result = try? await LXUserAPIService.prefetchResolver.resolveMusicURL(
                for: next.normalizedForLXPlayback(), quality: request.quality, excluded: self.cooling)
            guard !Task.isCancelled, self.target == request, self.key(next) == request else { return }
            self.cached = result
            self.expiry = self.now + 60
        }
    }

    func take(_ track: Track) -> LXUserAPIService.ResolvedURL? {
        defer { clear() }
        guard target == key(track), now < expiry, let cached,
              !UserDefaults.standard.bool(forKey: "imusic.disablePrefetch") else { return nil }
        return cached
    }

    static func format(_ track: AVAssetTrack) async -> String? {
        guard let descriptions = try? await track.load(.formatDescriptions),
              let description = descriptions.first,
              let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee else { return nil }
        let code = format.mFormatID.bigEndian
        let name = withUnsafeBytes(of: code) { String(decoding: $0, as: UTF8.self) }
            .trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        var fields = [name.isEmpty ? "未知编码" : name]
        if format.mSampleRate > 0 { fields.append(String(format: "%g kHz", format.mSampleRate / 1000)) }
        if format.mBitsPerChannel > 0 { fields.append("\(format.mBitsPerChannel) bit") }
        if format.mChannelsPerFrame > 0 { fields.append("\(format.mChannelsPerFrame) 声道") }
        if let rate = try? await track.load(.estimatedDataRate), rate.isFinite, rate > 0 {
            fields.append(String(format: "约 %.0f kbps", rate / 1000))
        }
        return fields.joined(separator: " · ")
    }
}
#endif
