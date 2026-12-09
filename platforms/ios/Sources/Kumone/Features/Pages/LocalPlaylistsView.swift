import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import PhotosUI
import UIKit
#endif

struct LocalPlaylistsView: View {
    var isLibraryRoot = true
    @StateObject private var store = LocalPlaylistStore.shared
    @State private var showImport = false
    @State private var showCreate = false
    @State private var showSourceManager = false
    @State private var showReorderPlaylists = false
    @State private var isSelectingPlaylists = false
    @State private var selectedPlaylistIDs = Set<UUID>()
    @State private var showDeleteSelectedPlaylists = false

    var body: some View {
        List {
            if isLibraryRoot {
                Section {
                    NavigationLink {
                        LocalPlaylistsView(isLibraryRoot: false)
                    } label: {
                        libraryRow("播放列表", icon: "music.note.list")
                    }
                    .accessibilityIdentifier("libraryPlaylists")
                    categoryLink(.artists)
                    categoryLink(.albums)
                    categoryLink(.songs)
                    #if os(iOS)
                    NavigationLink { DownloadsView() } label: {
                        libraryRow("已下载", icon: "arrow.down.circle")
                    }
                    .accessibilityIdentifier("libraryDownloads")
                    #endif
                }
                .listSectionSeparator(.hidden, edges: .top)

                Section {
                    if store.playlists.isEmpty {
                        Text("添加歌单后，封面会显示在这里。")
                            .foregroundStyle(.secondary)
                    } else {
                        CardGrid {
                            ForEach(store.playlists.sorted { $0.createdAt > $1.createdAt }.prefix(12)) { playlist in
                                NavigationLink(value: Destination.localPlaylist(playlist.id)) {
                                    CoverCardBody(
                                        coverURL: playlist.coverURL?.resizedImageURL(384),
                                        title: playlist.name,
                                        subtitle: "\(playlist.tracks.count) 首歌曲",
                                        customArtwork: {
                                            AnyView(LocalPlaylistArtwork(playlist: playlist)
                                                .background(.quaternary)
                                                .overlay {
                                                    if playlist.coverImageData == nil && playlist.coverURL == nil {
                                                        Image(systemName: "music.note.list")
                                                            .font(.largeTitle)
                                                            .foregroundStyle(Theme.accent)
                                                    }
                                                })
                                        }
                                    )
                                }
                                .buttonStyle(.interactiveCard)
                            }
                        }
                    }
                } header: {
                    Text("最近添加")
                        .font(.title2.bold())
                        .foregroundStyle(.primary)
                        .textCase(nil)
                        .padding(.top, 14)
                }
                .listRowSeparator(.hidden)
            } else {
                NavigationLink(value: Destination.likedSongs) {
                    libraryRow("我喜欢的音乐", icon: "star")
                }
                .accessibilityIdentifier("libraryLikedSongs")
                Section {
                    if store.playlists.isEmpty {
                        ContentUnavailableView {
                            Label("还没有播放列表", systemImage: "music.note.list")
                        } description: {
                            Text("创建播放列表，或导入你有权访问的公开歌单。")
                        } actions: {
                            Button("导入歌单") { showImport = true }
                                .buttonStyle(.borderedProminent)
                            Button("新建播放列表") { showCreate = true }
                        }
                        .listRowBackground(Color.clear)
                    }

                    ForEach(store.playlists) { playlist in
                        if isSelectingPlaylists {
                            Button {
                                togglePlaylistSelection(playlist.id)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: selectedPlaylistIDs.contains(playlist.id)
                                          ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selectedPlaylistIDs.contains(playlist.id) ? Theme.accent : .secondary)
                                    playlistListRow(playlist)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(playlist.name)，\(selectedPlaylistIDs.contains(playlist.id) ? "已选择" : "未选择")")
                        } else {
                            NavigationLink(value: Destination.localPlaylist(playlist.id)) {
                                playlistListRow(playlist)
                            }
                            .contextMenu {
                                ShareLink(item: store.exportText(playlist)) {
                                    Label("导出歌单", systemImage: "square.and.arrow.up")
                                }
                                Button("删除歌单", role: .destructive) { store.delete(id: playlist.id) }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) { store.delete(id: playlist.id) } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .onMove { offsets, destination in
                        store.movePlaylists(fromOffsets: offsets, toOffset: destination)
                    }
                }
            }
            #if os(iOS)
            PlayerClearanceSpacer().listRowSeparator(.hidden)
            #endif
        }
        .listStyle(.plain)
        // Same side margin as every other page instead of the bare list inset.
        .contentMargins(.horizontal, Theme.Layout.contentInset - 16, for: .scrollContent)
        .tint(Theme.accent)
        .navigationTitle(isLibraryRoot ? "资料库" : "播放列表")
#if os(iOS)
        .refreshable {
            let sync = LXSyncService.shared
            guard !sync.endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            do {
                try await sync.refreshFromServer()
            } catch {
                // LXSyncService publishes connection/sync errors for the sync
                // screen; keep the pull gesture itself from surfacing a
                // duplicate SwiftUI error presentation.
            }
        }
#endif
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if isSelectingPlaylists {
                    Button("完成") {
                        isSelectingPlaylists = false
                        selectedPlaylistIDs.removeAll()
                    }
                } else if !isLibraryRoot {
                    Button("编辑") { isSelectingPlaylists = true }
                        .disabled(store.playlists.isEmpty)
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if isSelectingPlaylists {
                    Button(allPlaylistsSelected ? "取消全选" : "全选") {
                        if allPlaylistsSelected {
                            selectedPlaylistIDs.removeAll()
                        } else {
                            selectedPlaylistIDs = Set(store.playlists.map(\.id))
                        }
                    }
                    Button("删除 \(selectedExistingPlaylistIDs.count)", role: .destructive) {
                        showDeleteSelectedPlaylists = true
                    }
                    .disabled(selectedExistingPlaylistIDs.isEmpty)
                } else {
                    Menu {
                        if isLibraryRoot {
                            NavigationLink(value: Destination.recents) {
                                Label("最近播放", systemImage: "clock")
                            }
                            NavigationLink(value: Destination.collections) {
                                Label("我的收藏", systemImage: "square.stack")
                            }
                            NavigationLink { LXSyncSettingsView() } label: {
                                Label("同步资料库", systemImage: "arrow.triangle.2.circlepath")
                            }
                            .accessibilityIdentifier("librarySyncEntry")
                            Divider()
                        } else {
                            Button {
                                showReorderPlaylists = true
                            } label: {
                                Label("调整歌单顺序", systemImage: "line.3.horizontal")
                            }
                        }
                        Button {
                            showImport = true
                        } label: {
                            Label("导入歌单", systemImage: "square.and.arrow.down")
                        }
                        Button {
                            showSourceManager = true
                        } label: {
                            Label("管理 LX 音源", systemImage: "waveform.badge.plus")
                        }
                        NavigationLink {
                            SettingsView()
                        } label: {
                            Label("设置", systemImage: "gearshape")
                        }
                    } label: {
                        // Plain glyph; the toolbar glass already draws the circle.
                        Image(systemName: "ellipsis")
                            .accessibilityLabel("更多资料库选项")
                            .accessibilityIdentifier("libraryMoreOptions")
                    }
                    Button {
                        showCreate = true
                    } label: {
                        Image(systemName: "plus")
                            .accessibilityLabel("新建播放列表")
                    }
                }
            }
        }
        .sheet(isPresented: $showSourceManager) {
            NavigationStack {
                LXSourceManagerView()
            }
        }
        .sheet(isPresented: $showReorderPlaylists) {
            ReorderLocalPlaylistsSheet()
        }
        .sheet(isPresented: $showImport) {
            ImportPlaylistSheet()
        }
        .sheet(isPresented: $showCreate) {
            NavigationStack {
                NewLocalPlaylistSheet(create: { name, artwork in
                    store.create(name: name, coverImageData: artwork)
                })
            }
        }
        .confirmationDialog(
            "删除选中的 \(selectedExistingPlaylistIDs.count) 个歌单？",
            isPresented: $showDeleteSelectedPlaylists,
            titleVisibility: .visible
        ) {
            Button("删除歌单", role: .destructive) {
                store.delete(ids: selectedExistingPlaylistIDs)
                selectedPlaylistIDs.removeAll()
                isSelectingPlaylists = false
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("这些歌单将从 iMusic 资料库中移除。")
        }
    }

    private func categoryLink(_ category: LibraryCategoryView.Category) -> some View {
        NavigationLink {
            LibraryCategoryView(category: category)
        } label: {
            libraryRow(LocalizedStringKey(category.rawValue), icon: category.icon)
        }
    }

    private func libraryRow(_ title: LocalizedStringKey, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(Theme.accent)
                .frame(width: 26)
            Text(title)
                .foregroundStyle(.primary)
        }
        .font(.body)
        .frame(minHeight: 36)
    }

    private func playlistListRow(_ playlist: LocalPlaylist) -> some View {
        HStack(spacing: 12) {
            LocalPlaylistArtwork(playlist: playlist)
                .frame(width: 56, height: 56)
                .background(.quaternary.opacity(0.6))
                .overlay {
                    if playlist.coverImageData == nil && playlist.coverURL == nil {
                        Image(systemName: "music.note.list")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name).font(.body).lineLimit(1)
                Text(["\(playlist.tracks.count) 首歌曲", playlist.sourceName]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }

    private var allPlaylistsSelected: Bool {
        !currentPlaylistIDs.isEmpty && currentPlaylistIDs.isSubset(of: selectedPlaylistIDs)
    }

    private var currentPlaylistIDs: Set<UUID> {
        Set(store.playlists.map(\.id))
    }

    private var selectedExistingPlaylistIDs: Set<UUID> {
        selectedPlaylistIDs.intersection(currentPlaylistIDs)
    }

    private func togglePlaylistSelection(_ id: UUID) {
        if selectedPlaylistIDs.contains(id) {
            selectedPlaylistIDs.remove(id)
        } else {
            selectedPlaylistIDs.insert(id)
        }
    }

}

private struct LibraryCategoryView: View {
    enum Category: String {
        case songs = "歌曲"
        case artists = "艺人"
        case albums = "专辑"

        var icon: String {
            switch self {
            case .songs: "music.note"
            case .artists: "music.microphone"
            case .albums: "square.stack"
            }
        }
    }

    let category: Category
    @ObservedObject private var store = LocalPlaylistStore.shared
    #if os(iOS)
    @ObservedObject private var downloads = DownloadManager.shared
    #endif

    var body: some View {
        tracksPage
            .navigationTitle(category.rawValue)
    }

    @ViewBuilder
    private var tracksPage: some View {
        let songs = libraryTracks
        if songs.isEmpty {
            EmptyStateView(icon: category.icon, title: "资料库暂无内容")
        } else if category == .songs {
            songList(songs)
        } else {
            let items = groupedTracks(songs)
            if items.isEmpty {
                EmptyStateView(icon: category.icon, title: "资料库暂无内容")
            } else {
                List {
                    ForEach(items) { item in
                        NavigationLink {
                            songList(item.tracks).navigationTitle(item.title)
                        } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title)
                                    if category == .albums, let track = item.tracks.first {
                                        Text(track.artistNames).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            } icon: {
                                Image(systemName: category.icon)
                            }
                        }
                    }
                    PlayerClearanceSpacer().listRowSeparator(.hidden)
                }
                .listStyle(.plain)
            }
        }
    }

    private struct Group: Identifiable {
        let id: String
        let title: String
        var tracks: [Track] = []
    }

    private func groupedTracks(_ tracks: [Track]) -> [Group] {
        var groups: [String: Group] = [:]
        for track in tracks {
            switch category {
            case .artists:
                for name in Set(track.artists.map(\.name)) where !name.isEmpty {
                    groups[name, default: Group(id: name, title: name)].tracks.append(track)
                }
            case .albums:
                let album = track.album
                guard !album.name.isEmpty else { continue }
                let identity = album.id > 0 ? String(album.id) : track.artistNames
                let id = "\(track.source ?? "wy")|\(album.name)|\(identity)"
                groups[id, default: Group(id: id, title: album.name)].tracks.append(track)
            case .songs:
                break
            }
        }
        return groups.values.sorted {
            let titleOrder = $0.title.localizedStandardCompare($1.title)
            return titleOrder == .orderedSame ? $0.id < $1.id : titleOrder == .orderedAscending
        }
    }

    private var libraryTracks: [Track] {
        var tracks = store.favoriteTracks + store.playlists.flatMap(\.tracks)
        #if os(iOS)
        tracks += downloads.records.map(\.track)
        #endif
        var seen = Set<String>()
        return tracks.filter { seen.insert($0.playbackKey).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func songList(_ tracks: [Track]) -> some View {
        ScrollView {
            TrackListView(tracks: tracks)
                .padding(.horizontal, Theme.Layout.contentInset - 10)
            PlayerClearanceSpacer()
        }
    }
}

struct LikedSongsView: View {
    @StateObject private var store = LocalPlaylistStore.shared
    @ObservedObject private var qqSession = QQMusicSessionStore.shared
    @ObservedObject private var qqPlaylists = QQMusicPlaylistSyncStore.shared
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var account: AccountStore
    @Environment(\.openLogin) private var openLogin
    @State private var query = ""
    @State private var isImportingAccountFavorites = false
    @State private var isImportingQQFavorites = false
    @State private var isSelectingFavorites = false
    @State private var selectedFavoriteKeys = Set<String>()

    private var visibleTracks: [Track] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.favoriteTracks }
        return store.favoriteTracks.filter { track in
            track.name.localizedCaseInsensitiveContains(query)
                || track.artistNames.localizedCaseInsensitiveContains(query)
                || track.album.name.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                CollectionHeader(
                    title: String(localized: "我喜欢的音乐"),
                    curator: String(localized: "iMusic 资料库"),
                    detail: isImportingAccountFavorites || isImportingQQFavorites
                        ? String(localized: "正在导入账号收藏…")
                        : nil,
                    description: String(localized: "账号收藏会复制到 iMusic 资料库；在这里的收藏和删除不会写回网易云或 QQ 音乐。"),
                    playDisabled: visibleTracks.isEmpty,
                    onPlay: { player.play(tracks: visibleTracks, source: .none) },
                    onShuffle: { player.playShuffled(tracks: visibleTracks, source: .none) }
                ) {
                    LinearGradient(
                        colors: [Theme.accent, Theme.accentDeep],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .overlay {
                        Image(systemName: "star.fill")
                            .font(.system(size: 88, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .accessibilityHidden(true)
                }

                if store.favoriteTracks.isEmpty {
                    EmptyStateView(
                        icon: "star",
                        title: "还没有收藏歌曲",
                        subtitle: "在播放器或歌曲菜单中点按收藏按钮，即可将歌曲加入资料库"
                    )
                    .frame(minHeight: 260)
                } else {
                    if visibleTracks.isEmpty {
                        EmptyStateView(
                            icon: "magnifyingglass",
                            title: "没有匹配的歌曲",
                            subtitle: "试试搜索歌曲名、歌手或专辑"
                        )
                        .frame(minHeight: 220)
                    } else {
                        TrackListView(
                            tracks: visibleTracks,
                            source: .none,
                            selectedTrackKeys: isSelectingFavorites ? $selectedFavoriteKeys : nil
                        )
                        .padding(.horizontal, Theme.Layout.contentInset - 10)
                    }
                }

                PlayerClearanceSpacer()
            }
            .padding(.top, 14)
        }
        .navigationTitle("我喜欢的音乐")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if !store.favoriteTracks.isEmpty {
                    Button {
                        isSelectingFavorites.toggle()
                        if !isSelectingFavorites { selectedFavoriteKeys.removeAll() }
                    } label: {
                        Label(isSelectingFavorites ? "完成选择" : "选择歌曲",
                              systemImage: isSelectingFavorites ? "checkmark" : "checklist")
                    }
                }
                if isSelectingFavorites, !visibleTracks.isEmpty {
                    let keys = Set(visibleTracks.map(\.playbackKey))
                    let allSelected = keys.isSubset(of: selectedFavoriteKeys)
                    Button(allSelected ? "取消全选" : "全选") {
                        if allSelected { selectedFavoriteKeys.subtract(keys) }
                        else { selectedFavoriteKeys.formUnion(keys) }
                    }
                    .accessibilityIdentifier("favoriteSelectAll")
                }
                if isSelectingFavorites, !selectedFavoriteKeys.isEmpty {
                    Button(role: .destructive) {
                        store.removeFavorites(playbackKeys: selectedFavoriteKeys)
                        selectedFavoriteKeys.removeAll()
                        isSelectingFavorites = false
                    } label: {
                        Label("删除所选（\(selectedFavoriteKeys.count)）", systemImage: "trash")
                    }
                }
                if !isSelectingFavorites {
                    // Account imports are occasional maintenance actions, so
                    // they move off the page body into one toolbar menu.
                    Menu {
                        Button(action: importAccountFavorites) {
                            Label("从网易云导入红心", systemImage: "icloud.and.arrow.down")
                        }
                        .disabled(isImportingAccountFavorites)
                        Button(action: importQQFavorites) {
                            Label("从 QQ 音乐导入收藏", systemImage: "arrow.down.circle")
                        }
                        .disabled(isImportingQQFavorites || qqPlaylists.isImporting)
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("导入账号收藏")
                }
            }
        }
        .searchable(text: $query, prompt: "搜索收藏歌曲")
    }

    private func importAccountFavorites() {
        guard !isImportingAccountFavorites else { return }
        guard account.hasAuthCookie else {
            openLogin()
            return
        }
        isImportingAccountFavorites = true
        Task {
            defer { isImportingAccountFavorites = false }
            do {
                let report = try await account.importLikedSongsToLocalLibrary()
                ToastCenter.shared.show("已检查网易云红心 \(report.remoteCount) 首，新增 \(report.addedCount) 首")
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    private func importQQFavorites() {
        guard !isImportingQQFavorites else { return }
        guard qqSession.isLoggedIn else {
            openLogin()
            return
        }
        isImportingQQFavorites = true
        Task {
            defer { isImportingQQFavorites = false }
            do {
                let report = try await qqPlaylists.importLikedSongsToLocalLibrary()
                ToastCenter.shared.show("已检查 QQ 收藏 \(report.remoteCount) 首，新增 \(report.addedCount) 首")
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

}

struct ImportPlaylistSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var store = LocalPlaylistStore.shared
    @State private var input = ""
    @State private var isImporting = false
    @State private var showFileImporter = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("粘贴歌单") {
                    TextEditor(text: $input)
                        .frame(minHeight: 180)
                        .font(.body)
                        .overlay(alignment: .topLeading) {
                            if input.isEmpty {
                                Text("粘贴公开歌单链接、包含链接的分享文字，或其他音乐软件导出的歌单 JSON。")
                                    .foregroundStyle(.tertiary)
                                    .padding(.top, 8)
                                    .padding(.trailing, 8)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .allowsHitTesting(false)
                            }
                        }
                }

                Section {
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("选择 JSON / 文本文件", systemImage: "doc.badge.plus")
                    }
                    .frame(minHeight: 44)
                    Button {
                        importPlaylist()
                    } label: {
                        HStack {
                            Text(isImporting ? "正在导入…" : "开始导入")
                            Spacer()
                            if isImporting { ProgressView() }
                        }
                    }
                    .disabled(isImporting || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .frame(minHeight: 44)
                }

                Section("说明") {
                    Text("支持网易云、QQ 音乐、酷狗和酷我的公开歌单链接。导入的歌单保存为本地副本，播放使用你已启用的 LX 音源。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .navigationTitle("导入歌单")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.item],
                allowsMultipleSelection: false
            ) { result in
                guard case .success(let urls) = result, let url = urls.first else { return }
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                do {
                    input = try readTextFile(at: url)
                } catch {
                    errorMessage = "读取文件失败：\(error.localizedDescription)"
                }
            }
            .alert("导入失败", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("确定", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
    }

    private func importPlaylist() {
        isImporting = true
        Task {
            do {
                _ = try await store.importPlaylist(from: input)
                isImporting = false
                dismiss()
            } catch {
                isImporting = false
                errorMessage = error.localizedDescription
            }
        }
    }

    private func readTextFile(at url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        for encoding in [String.Encoding.utf8, .utf16, .utf16LittleEndian,
                         .utf16BigEndian, .utf32, .utf32LittleEndian,
                         .utf32BigEndian, .windowsCP1252] {
            if let text = String(data: data, encoding: encoding), !text.isEmpty {
                return text
            }
        }
        throw CocoaError(.fileReadInapplicableStringEncoding)
    }
}

struct NewLocalPlaylistSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var artworkData: Data?
    @State private var isLoadingPhoto = false
    #if os(iOS)
    @State private var photo: PhotosPickerItem?
    #endif
    let create: (String, Data?) -> UUID?
    var onCreated: (String, UUID) -> Void = { _, _ in }

    var body: some View {
        Form {
            Section("播放列表") {
                TextField("名称", text: $name)
                    .accessibilityIdentifier("newLocalPlaylistName")
            }
            Section("封面图片") {
                #if os(iOS)
                PhotosPicker(selection: $photo, matching: .images) {
                    HStack(spacing: 14) {
                        if let artworkData, let image = UIImage(data: artworkData) {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 64, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        } else {
                            Image(systemName: "photo.badge.plus")
                                .font(.title2)
                                .foregroundStyle(Theme.accent)
                                .frame(width: 64, height: 64)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                        }
                        Text(isLoadingPhoto ? "正在载入…" : artworkData == nil ? "选择照片（可选）" : "更换照片")
                        Spacer()
                        if artworkData != nil {
                            Button("移除") { artworkData = nil; photo = nil }
                                .buttonStyle(.borderless)
                        }
                    }
                }
                .task(id: photo) {
                    guard let photo else { return }
                    isLoadingPhoto = true
                    defer { isLoadingPhoto = false }
                    guard let rawData = try? await photo.loadTransferable(type: Data.self),
                          let image = UIImage(data: rawData),
                          let normalized = image.resizedPlaylistArtworkData() else { return }
                    artworkData = normalized
                }
                Text("未选择时，使用播放列表中第一首歌曲的专辑封面。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                #endif
            }
        }
        .navigationTitle("新建本地歌单")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("创建") {
                    guard let id = create(name, artworkData) else { return }
                    onCreated(name.trimmingCharacters(in: .whitespacesAndNewlines), id)
                    dismiss()
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || isLoadingPhoto)
                .accessibilityIdentifier("createLocalPlaylist")
            }
        }
    }
}

#if os(iOS)
private extension UIImage {
    /// Keep persisted custom covers compact and independent of the source photo's
    /// original resolution/metadata.
    func resizedPlaylistArtworkData() -> Data? {
        let maxDimension: CGFloat = 768
        let scale = min(1, maxDimension / max(size.width, size.height))
        let target = CGSize(width: max(1, (size.width * scale).rounded()),
                            height: max(1, (size.height * scale).rounded()))
        let renderer = UIGraphicsImageRenderer(size: target)
        return renderer.jpegData(withCompressionQuality: 0.82) { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
#endif

private struct LocalPlaylistArtwork: View {
    let playlist: LocalPlaylist

    var body: some View {
        Group {
            #if os(iOS)
            if let data = playlist.coverImageData, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                CachedAsyncImage(url: playlist.coverURL?.resizedImageURL(160), animated: false)
            }
            #else
            CachedAsyncImage(url: playlist.coverURL?.resizedImageURL(160), animated: false)
            #endif
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

struct LocalPlaylistDetailView: View {
    let playlistID: UUID

    @StateObject private var store = LocalPlaylistStore.shared
    @EnvironmentObject private var player: PlayerService
    @State private var showRename = false
    @State private var renameText = ""
    @State private var showAddTracks = false
    @State private var showReorderTracks = false
    @State private var playlistQuery = ""
    @State private var isSelectingTracks = false
    @State private var selectedTrackKeys = Set<String>()
    var body: some View {
        ScrollView {
            if let playlist = store.playlist(id: playlistID) {
                VStack(alignment: .leading, spacing: 18) {
                    CollectionHeader(
                        title: playlist.name,
                        curator: playlist.sourceName ?? String(localized: "iMusic 资料库"),
                        detail: playlist.updatedAt.map {
                            "更新于 \($0.formatted(date: .abbreviated, time: .omitted))"
                        },
                        playDisabled: playlist.tracks.isEmpty,
                        onPlay: { player.play(tracks: playlist.tracks, source: .none) },
                        onShuffle: { player.playShuffled(tracks: playlist.tracks, source: .none) }
                    ) {
                        LocalPlaylistArtwork(playlist: playlist)
                            .overlay {
                                if playlist.coverImageData == nil && playlist.coverURL == nil {
                                    Image(systemName: "music.note.list")
                                        .font(.system(size: 56, weight: .light))
                                        .foregroundStyle(.secondary)
                                }
                            }
                    }

                    if playlist.tracks.isEmpty {
                        EmptyStateView(icon: "music.note.list", title: "歌单暂无歌曲")
                            .frame(minHeight: 260)
                    } else {
                        TrackListView(
                            tracks: filteredTracks(playlist.tracks),
                            source: .none,
                            onRemoved: { track in
                                store.remove(track, from: playlistID)
                                selectedTrackKeys.remove(track.playbackKey)
                            },
                            selectedTrackKeys: isSelectingTracks ? $selectedTrackKeys : nil
                        )
                        .padding(.horizontal, Theme.Layout.contentInset - 10)
                    }
                }
                .padding(.vertical, Theme.Layout.contentInset)
            } else {
                ErrorStateView(message: "歌单不存在") {}
                    .frame(minHeight: 360)
            }
            PlayerClearanceSpacer()
        }
        .navigationTitle(store.playlist(id: playlistID)?.name ?? "歌单")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    isSelectingTracks.toggle()
                    if !isSelectingTracks { selectedTrackKeys.removeAll() }
                } label: {
                    Label(isSelectingTracks ? "完成选择" : "选择歌曲",
                          systemImage: isSelectingTracks ? "checkmark" : "checklist")
                }
                if isSelectingTracks, let playlist = store.playlist(id: playlistID) {
                    let keys = Set(filteredTracks(playlist.tracks).map(\.playbackKey))
                    let allSelected = !keys.isEmpty && keys.isSubset(of: selectedTrackKeys)
                    Button(allSelected ? "取消全选" : "全选") {
                        if allSelected { selectedTrackKeys.subtract(keys) }
                        else { selectedTrackKeys.formUnion(keys) }
                    }
                    .disabled(keys.isEmpty)
                    .accessibilityIdentifier("playlistSelectAll")
                }
                if isSelectingTracks, let playlist = store.playlist(id: playlistID), !selectedTrackKeys.isEmpty {
                    Button {
                        showAddTracks = true
                    } label: {
                        Label("加入歌单", systemImage: "text.badge.plus")
                    }
                    Button(role: .destructive) {
                        store.remove(selectedTracks(from: playlist), from: playlistID)
                        selectedTrackKeys.removeAll()
                        isSelectingTracks = false
                    } label: {
                        Label("删除所选", systemImage: "trash")
                    }
                }
                if !isSelectingTracks, let playlist = store.playlist(id: playlistID) {
                    // One "⋯" menu instead of a row of five toolbar glyphs.
                    Menu {
                        #if os(iOS)
                        PlaylistDownloadAction(title: playlist.name, tracks: playlist.tracks)
                        #endif
                        if !playlist.tracks.isEmpty {
                            Button {
                                showAddTracks = true
                            } label: {
                                Label("添加到歌单", systemImage: "text.badge.plus")
                            }
                            Button {
                                showReorderTracks = true
                            } label: {
                                Label("调整歌曲顺序", systemImage: "line.3.horizontal")
                            }
                        }
                        ShareLink(item: store.exportText(playlist)) {
                            Label("导出歌单", systemImage: "square.and.arrow.up")
                        }
                        Button {
                            renameText = playlist.name
                            showRename = true
                        } label: {
                            Label("重命名", systemImage: "pencil")
                        }
                        Divider()
                        Button(role: .destructive) {
                            store.delete(id: playlistID)
                        } label: {
                            Label("删除歌单", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("歌单选项")
                }
            }
        }
        .alert("重命名歌单", isPresented: $showRename) {
            TextField("歌单名称", text: $renameText)
            Button("保存") { store.rename(id: playlistID, name: renameText) }
            Button("取消", role: .cancel) {}
        }
        .sheet(isPresented: $showAddTracks) {
            if let playlist = store.playlist(id: playlistID) {
                let tracks = selectedTracks(from: playlist)
                AddToPlaylistSheet(
                    tracks: tracks.isEmpty ? playlist.tracks : tracks,
                    excludingPlaylist: playlistID
                )
            }
        }
        .sheet(isPresented: $showReorderTracks) {
            ReorderLocalTracksSheet(playlistID: playlistID)
        }
        .searchable(text: $playlistQuery, prompt: "搜索此歌单")
    }

    private func filteredTracks(_ tracks: [Track]) -> [Track] {
        let query = playlistQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return tracks }
        return tracks.filter { track in
            track.name.localizedCaseInsensitiveContains(query)
                || track.artistNames.localizedCaseInsensitiveContains(query)
                || track.album.name.localizedCaseInsensitiveContains(query)
        }
    }

    private func selectedTracks(from playlist: LocalPlaylist) -> [Track] {
        playlist.tracks.filter { selectedTrackKeys.contains($0.playbackKey) }
    }

}

private struct ReorderLocalPlaylistsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var store = LocalPlaylistStore.shared
    @State private var editMode: EditMode = .active

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.playlists) { playlist in
                    HStack(spacing: 12) {
                        CachedAsyncImage(url: playlist.coverURL?.resizedImageURL(128), animated: false)
                            .frame(width: 48, height: 48)
                            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(playlist.name).font(.body.weight(.medium)).lineLimit(1)
                            Text("\(playlist.tracks.count) 首歌曲")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .onMove(perform: store.movePlaylists)
                .onDelete { offsets in
                    for playlist in offsets.sorted(by: >).map({ store.playlists[$0] }) {
                        store.delete(id: playlist.id)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .environment(\.editMode, $editMode)
            .navigationTitle("歌单顺序")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    EditButton()
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #endif
    }
}

private struct ReorderLocalTracksSheet: View {
    let playlistID: UUID

    @Environment(\.dismiss) private var dismiss
    @StateObject private var store = LocalPlaylistStore.shared
    @State private var editMode: EditMode = .active

    var body: some View {
        NavigationStack {
            Group {
                if let playlist = store.playlist(id: playlistID) {
                    List {
                        ForEach(playlist.tracks, id: \.playbackKey) { track in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(track.name).font(.body.weight(.medium)).lineLimit(1)
                                Text(track.artistNames).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .onMove { offsets, destination in
                            store.moveTracks(fromOffsets: offsets, toOffset: destination, in: playlistID)
                        }
                        .onDelete { offsets in
                            guard let playlist = store.playlist(id: playlistID) else { return }
                            store.remove(offsets.map { playlist.tracks[$0] }, from: playlistID)
                        }
                    }
                    .listStyle(.insetGrouped)
                    .environment(\.editMode, $editMode)
                } else {
                    EmptyStateView(icon: "music.note.list", title: "歌单不存在")
                }
            }
            .navigationTitle("歌曲顺序")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    EditButton()
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #endif
    }
}
