#if os(iOS)
import ActivityKit
import Foundation

/// Shared with the optional widget target. Retain all fields used by legacy activities.
@available(iOS 16.1, *)
public struct MoumusicPlaybackActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var title: String
        public var artist: String
        public var artworkURL: String?
        public var elapsed: TimeInterval
        public var duration: TimeInterval
        public var isPlaying: Bool
        public var playbackRate: Double
        public var updatedAt: Date

        public init(
            title: String,
            artist: String,
            artworkURL: String?,
            elapsed: TimeInterval,
            duration: TimeInterval,
            isPlaying: Bool,
            playbackRate: Double = 1,
            updatedAt: Date = .now
        ) {
            self.title = title
            self.artist = artist
            self.artworkURL = artworkURL
            self.elapsed = max(0, elapsed)
            self.duration = max(0, duration)
            self.isPlaying = isPlaying
            self.playbackRate = max(0.1, playbackRate)
            self.updatedAt = updatedAt
        }

        private enum CodingKeys: String, CodingKey {
            case title, artist, artworkURL, elapsed, duration, isPlaying, playbackRate, updatedAt
        }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            title = try values.decode(String.self, forKey: .title)
            artist = try values.decode(String.self, forKey: .artist)
            artworkURL = try values.decodeIfPresent(String.self, forKey: .artworkURL)
            elapsed = max(0, try values.decode(TimeInterval.self, forKey: .elapsed))
            duration = max(0, try values.decode(TimeInterval.self, forKey: .duration))
            isPlaying = try values.decode(Bool.self, forKey: .isPlaying)
            playbackRate = max(0.1, try values.decodeIfPresent(Double.self, forKey: .playbackRate) ?? 1)
            updatedAt = try values.decode(Date.self, forKey: .updatedAt)
        }

        public var playbackInterval: ClosedRange<Date> {
            let safeRate = max(playbackRate, 0.1)
            let safeDuration = max(duration, 1)
            let safeElapsed = min(max(elapsed, 0), safeDuration)
            let start = updatedAt.addingTimeInterval(-safeElapsed / safeRate)
            return start...start.addingTimeInterval(safeDuration / safeRate)
        }
    }

    public var sessionID: String

    public init(sessionID: String) {
        self.sessionID = sessionID
    }
}

#if !IMUSIC_WIDGET
import UIKit

@MainActor
final class MoumusicPlaybackActivityManager {
    static let shared = MoumusicPlaybackActivityManager()
    static let installed = Bundle.main.object(forInfoDictionaryKey: "NSSupportsLiveActivities") as? Bool == true
    private typealias PlaybackActivity = Activity<MoumusicPlaybackActivityAttributes>
    private var activity: PlaybackActivity?
    private var updateTask: Task<Void, Never>?

    private init() {}

    func endExistingActivities() {
        updateTask?.cancel()
        activity = nil
        let previous = PlaybackActivity.activities
        Task {
            for activity in previous { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func refresh(_ player: PlayerService, elapsed: TimeInterval, rate: Double) {
        guard Self.installed, UserDefaults.standard.bool(forKey: "imusic.liveActivity"),
              let track = player.currentTrack, !IOSUITestMode.isEnabled else { return }
        guard rate > 0, player.isPlaying else {
            if activity != nil { endExistingActivities() }
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = MoumusicPlaybackActivityAttributes.ContentState(
            title: String(track.name.prefix(120)), artist: String(track.artistNames.prefix(120)), artworkURL: nil,
            elapsed: elapsed.isFinite ? elapsed : 0, duration: player.duration.isFinite ? player.duration : 0,
            isPlaying: true, playbackRate: rate)
        let content = ActivityContent(state: state, staleDate: state.playbackInterval.upperBound.addingTimeInterval(30))
        if let activity, activity.activityState == .active || activity.activityState == .stale {
            let old = activity.content.state
            let expected = old.elapsed + Date.now.timeIntervalSince(old.updatedAt) * old.playbackRate
            guard old.title != state.title || old.artist != state.artist || old.duration != state.duration
                || old.playbackRate != rate || abs(expected - elapsed) > 2 else { return }
            updateTask?.cancel()
            updateTask = Task { await activity.update(content) }
        } else if UIApplication.shared.applicationState == .active {
            do {
                activity = try PlaybackActivity.request(attributes: .init(sessionID: UUID().uuidString),
                                                         content: content, pushType: nil)
            } catch {
                UserDefaults.standard.set(false, forKey: "imusic.liveActivity")
                ToastCenter.shared.show("无法启动实时活动，请检查系统权限")
            }
        }
    }
}
#endif
#endif
