import SwiftUI

/// iOS 26 Liquid Glass 守卫：26+ 用系统 glassEffect，低版本回退材质
extension View {
    @ViewBuilder func liquidGlass(cornerRadius: CGFloat = 20) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            self.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius))
        }
    }
    @ViewBuilder func liquidGlassButton() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            self.background(.ultraThinMaterial, in: Capsule())
        }
    }
}

struct ContentView: View {
    @StateObject private var player = Player()
    @State private var loggedIn = SodaAPI.shared.isLoggedIn
    @State private var showLogin = false
    @State private var mode: String? = nil // nil=播放推荐 familiar=熟悉 fresh=新鲜
    @State private var tracks: [Track] = []
    @State private var playlists: [Playlist] = []
    @State private var loading = false
    @State private var errorText: String?
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { recommendPage }
                .tabItem { Label("推荐", systemImage: "sparkles") }.tag(0)
            NavigationStack { libraryPage }
                .tabItem { Label("我的收藏", systemImage: "heart.fill") }.tag(1)
        }
        .safeAreaInset(edge: .bottom) { miniPlayer }
        .sheet(isPresented: $showLogin) {
            LoginView { loggedIn = true; Task { await loadAll() } }
        }
        .task { if loggedIn { await loadAll() } }
    }

    private var recommendPage: some View {
        List {
            Section {
                Picker("模式", selection: $mode) {
                    Text("播放推荐").tag(String?.none)
                    Text("熟悉模式").tag(String?.some("familiar"))
                    Text("新鲜模式").tag(String?.some("fresh"))
                }.pickerStyle(.segmented)
                .onChange(of: mode) { Task { await loadRecommend(reset: true) } }
            }
            if !loggedIn {
                Button("扫码登录汽水音乐") { showLogin = true }
            }
            if let errorText { Text(errorText).foregroundStyle(.red) }
            ForEach(Array(tracks.enumerated()), id: \.element.id) { i, track in
                TrackRow(track: track, playing: player.current?.id == track.id)
                    .contentShape(Rectangle())
                    .onTapGesture { player.play(queue: tracks, startAt: i) }
            }
            if loggedIn {
                Button(loading ? "加载中…" : "再来一批") { Task { await loadRecommend(reset: false) } }
                    .disabled(loading)
            }
        }
        .navigationTitle("汽水推荐")
        .refreshable { await loadRecommend(reset: true) }
    }

    private var libraryPage: some View {
        List {
            if !loggedIn {
                Button("扫码登录汽水音乐") { showLogin = true }
            }
            ForEach(playlists) { list in
                NavigationLink(value: list) {
                    HStack(spacing: 12) {
                        AsyncImage(url: list.coverURL) { $0.resizable().scaledToFill() }
                            placeholder: { Color.secondary.opacity(0.2) }
                            .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading) {
                            Text(list.title).lineLimit(1)
                            Text("\(list.kind) · \(list.trackCount) 首").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if loggedIn {
                Button("退出登录", role: .destructive) {
                    SodaAPI.shared.logout(); loggedIn = false; tracks = []; playlists = []
                }
            }
        }
        .navigationTitle("我的收藏")
        .navigationDestination(for: Playlist.self) { list in
            PlaylistPage(playlist: list, player: player)
        }
        .refreshable { await loadLibrary() }
    }

    @ViewBuilder private var miniPlayer: some View {
        if let track = player.current {
            HStack(spacing: 12) {
                AsyncImage(url: track.coverURL) { $0.resizable().scaledToFill() }
                    placeholder: { Color.secondary.opacity(0.2) }
                    .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.name).lineLimit(1).font(.subheadline.weight(.medium))
                    Text(player.errorText ?? track.artists).lineLimit(1)
                        .font(.caption).foregroundStyle(player.errorText == nil ? .secondary : .red)
                }
                Spacer()
                if player.loading { ProgressView() }
                Button { player.previous() } label: { Image(systemName: "backward.fill") }
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2)
                }
                Button { player.next() } label: { Image(systemName: "forward.fill") }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .liquidGlass(cornerRadius: 24)
            .padding(.horizontal, 12).padding(.bottom, 4)
        }
    }

    private func loadAll() async { await loadRecommend(reset: true); await loadLibrary() }
    private func loadRecommend(reset: Bool) async {
        guard loggedIn else { return }
        loading = true; defer { loading = false }
        do {
            let batch = try await SodaAPI.shared.recommendedTracks(mode: mode)
            tracks = reset ? batch : tracks + batch.filter { t in !tracks.contains { $0.id == t.id } }
            errorText = tracks.isEmpty ? "汽水没有返回推荐歌曲" : nil
        } catch { errorText = (error as? LocalizedError)?.errorDescription }
    }
    private func loadLibrary() async {
        guard loggedIn else { return }
        do { playlists = try await SodaAPI.shared.myPlaylists() }
        catch { errorText = (error as? LocalizedError)?.errorDescription }
    }
}

struct TrackRow: View {
    var track: Track; var playing: Bool
    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: track.coverURL) { $0.resizable().scaledToFill() }
                placeholder: { Color.secondary.opacity(0.2) }
                .frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(track.name).lineLimit(1).foregroundStyle(playing ? .tint : .primary)
                Text(track.artists).lineLimit(1).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if playing { Image(systemName: "waveform").foregroundStyle(.tint) }
            Text(durationText).font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }
    private var durationText: String {
        let s = track.durationMs / 1000
        return s > 0 ? String(format: "%d:%02d", s / 60, s % 60) : ""
    }
}

struct PlaylistPage: View {
    var playlist: Playlist
    @ObservedObject var player: Player
    @State private var tracks: [Track] = []
    @State private var errorText: String?
    var body: some View {
        List {
            if let errorText { Text(errorText).foregroundStyle(.red) }
            ForEach(Array(tracks.enumerated()), id: \.element.id) { i, track in
                TrackRow(track: track, playing: player.current?.id == track.id)
                    .contentShape(Rectangle())
                    .onTapGesture { player.play(queue: tracks, startAt: i) }
                    .swipeActions {
                        Button { Task { try? await SodaAPI.shared.setLiked(trackID: track.id, on: true) } }
                            label: { Label("喜欢", systemImage: "heart") }
                    }
            }
        }
        .navigationTitle(playlist.title)
        .task {
            do { tracks = try await SodaAPI.shared.playlistTracks(id: playlist.id) }
            catch { errorText = (error as? LocalizedError)?.errorDescription }
        }
    }
}
