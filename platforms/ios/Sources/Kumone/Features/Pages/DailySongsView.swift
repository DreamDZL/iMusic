import SwiftUI

struct DailySongsView: View {
    @State private var tracks: [Track] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var loadID = UUID()
    @ObservedObject private var library = LocalPlaylistStore.shared

    private var available: Bool {
        #if os(iOS)
        account.isLoggedIn || !library.radioSeeds.isEmpty
        #else
        account.isLoggedIn
        #endif
    }

    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var account: AccountStore
    @Environment(\.openLogin) private var openLogin

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if available {
                    header
                        .padding(.horizontal, Theme.Layout.contentInset)
                        .padding(.top, 16)
                }

                if !available {
                    loginState
                        .frame(minHeight: 300)
                } else if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else if let errorMessage {
                    ErrorStateView(message: errorMessage) {
                        Task { await load() }
                    }
                    .frame(minHeight: 300)
                } else if tracks.isEmpty {
                    EmptyStateView(icon: "calendar.badge.clock", title: "暂无每日推荐",
                                   subtitle: "收藏或收听更多歌曲后再试")
                        .frame(minHeight: 300)
                } else {
                    TrackListView(tracks: tracks, source: .daily, context: .daily)
                        .padding(.horizontal, Theme.Layout.contentInset - 10)
                }
                PlayerClearanceSpacer()
            }
        }
        .navigationTitle("每日推荐")
        .task(id: "\(account.profile?.userId ?? 0)-\(account.isLoggedIn)-\(available)") {
            tracks = []
            await load()
        }
        .refreshable { await load() }
    }

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            CachedAsyncImage(url: tracks.first?.album.picUrl?.resizedImageURL(1024))
                .frame(height: 220)
                .frame(maxWidth: .infinity)
                .clipped()
            LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.72)],
                           startPoint: .top, endPoint: .bottom)

            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "calendar")
                            .font(.system(size: 26, weight: .medium))
                        Text(dateString)
                            .font(.system(size: 14, weight: .medium))
                            .opacity(0.85)
                    }
                    Text("每日推荐")
                        .font(.system(size: 30, weight: .bold))
                    Text("根据你的音乐口味每日更新")
                        .font(.system(size: 12))
                        .opacity(0.7)
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.4), radius: 3, y: 1)

                Spacer()

                Button {
                    player.play(tracks: tracks, source: .daily, context: .daily)
                } label: {
                    Label("播放全部", systemImage: "play.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(Theme.accentGradient, in: Capsule())
                        .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
                }
                .buttonStyle(.pressable)
                .disabled(tracks.isEmpty || isLoading)
            }
            .padding(20)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
    }

    private var loginState: some View {
        VStack(spacing: 14) {
            Image(systemName: "calendar.badge.plus")
                .font(.system(size: 42, weight: .medium))
                .foregroundStyle(Theme.accent)
            Text("开启每日推荐")
                .font(.title3.weight(.semibold))
            Text("在 iMusic 收藏或收听歌曲，或登录网易云获取每日推荐。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Button("去登录") { openLogin() }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity)
    }

    private var dateString: String {
        let fmt = DateFormatter()
        fmt.locale = .current
        fmt.setLocalizedDateFormatFromTemplate("MMMdEEEE")
        return fmt.string(from: .now)
    }

    private func load() async {
        let request = UUID()
        loadID = request
        guard available else {
            isLoading = false
            errorMessage = nil
            return
        }
        let owner = account.profile?.userId
        isLoading = true
        errorMessage = nil
        do {
            #if os(iOS)
            let result = try await LocalRadioRecommendations.daily()
            #else
            let result = try await NeteaseAPI.dailyRecommendSongs()
            #endif
            guard !Task.isCancelled, request == loadID, account.profile?.userId == owner else { return }
            tracks = result.map { $0.normalizedForLXPlayback() }
            isLoading = false
        } catch {
            guard !Task.isCancelled, request == loadID, account.profile?.userId == owner else { return }
            isLoading = false
            errorMessage = error.localizedDescription
        }
    }
}
