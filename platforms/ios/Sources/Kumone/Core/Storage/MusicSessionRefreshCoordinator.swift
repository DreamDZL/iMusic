import Foundation

#if os(iOS)
@MainActor
public final class MusicSessionRefreshCoordinator {
    public static let shared = MusicSessionRefreshCoordinator()

    private let lastRefreshKey = "moumusic.provider-sessions.last-refresh."
    private var isRefreshing = false

    private init() {}

    /// Refreshes only when the last silent check is older than 12 hours.
    /// iOS may suspend arbitrary background network work, so this is invoked
    /// both when the scene becomes active and from any permitted background
    /// refresh entry point in the app shell.
    @discardableResult public func refreshIfNeeded(force: Bool = false) async -> Bool {
        guard !isRefreshing, !Task.isCancelled else { return false }
        isRefreshing = true
        defer { isRefreshing = false }
        let defaults = UserDefaults.standard
        func due(_ provider: String) -> Bool {
            let elapsed = Date().timeIntervalSince1970 - defaults.double(forKey: lastRefreshKey + provider)
            return force || elapsed < 0 || elapsed >= 12 * 60 * 60
        }
        var success = true
        let qq = QQMusicSessionStore.shared
        if qq.isLoggedIn, due("qq") {
            let revision = qq.sessionRevision
            let sync = QQMusicPlaylistSyncStore.shared
            let previous = sync.lastRefreshedAt
            await sync.refresh(force: true)
            guard !Task.isCancelled else { return false }
            if qq.sessionRevision == revision, sync.hasValidatedSnapshot(for: revision),
               sync.lastRefreshedAt != previous, sync.warningMessage == nil {
                defaults.set(Date().timeIntervalSince1970, forKey: lastRefreshKey + "qq")
            } else { success = false }
        }
        let kugou = KugouSessionStore.shared
        if kugou.isLoggedIn, due("kg") {
            if await kugou.refreshProfile(), !Task.isCancelled {
                defaults.set(Date().timeIntervalSince1970, forKey: lastRefreshKey + "kg")
            } else { success = false }
        }
        return success && !Task.isCancelled
    }
}
#endif
