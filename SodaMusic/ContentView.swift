import SwiftUI
import UIKit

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
    @State private var showPlayer = false
    @State private var didAutoStart = false

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { recommendPage }
                .tabItem { Label("推荐", systemImage: "sparkles") }.tag(0)
            NavigationStack { libraryPage }
                .tabItem { Label("我的收藏", systemImage: "heart.fill") }.tag(1)
        }
        .safeAreaInset(edge: .bottom) { miniPlayer }
        .sheet(isPresented: $showPlayer) { NowPlayingView(player: player) }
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
                    .onTapGesture { showPlayer = true }
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.name).lineLimit(1).font(.subheadline.weight(.medium))
                    Text(player.errorText ?? track.artists).lineLimit(1)
                        .font(.caption).foregroundStyle(player.errorText == nil ? Color.secondary : Color.red)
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

    private func loadAll() async {
        await loadRecommend(reset: true)
        autoStartRecommend()
        await loadLibrary()
    }

    /// QQ音乐简洁版式：打开 App（已登录）或刚登录完，直接进入推荐播放页
    private func autoStartRecommend() {
        guard loggedIn, !didAutoStart, player.current == nil, !tracks.isEmpty else { return }
        didAutoStart = true
        player.play(queue: tracks, startAt: 0)
        showPlayer = true
    }
    private func loadRecommend(reset: Bool) async {
        guard loggedIn else { return }
        loading = true; defer { loading = false }
        do {
            let batch = try await SodaAPI.shared.recommendedTracks(mode: mode)
            tracks = reset ? batch : tracks + batch.filter { t in !tracks.contains { $0.id == t.id } }
            // 上滑换歌续批：正在播推荐队列时把新一批接上，不打断当前歌
            if let cur = player.current, let idx = tracks.firstIndex(where: { $0.id == cur.id }) {
                player.queue = tracks; player.index = idx
            }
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
                Text(track.name).lineLimit(1).foregroundStyle(playing ? Color.accentColor : Color.primary)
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


/// 全屏播放页：封面大图 + 模糊取色背景 + 液态玻璃控制（参考苹果音乐，可区分：气泡点缀、红粉强调）
struct NowPlayingView: View {
    @ObservedObject var player: Player
    @Environment(\.dismiss) private var dismiss
    @State private var liked = false
    @State private var scrubbing: Double? = nil
    @State private var dragOffset: CGFloat = 0

    var body: some View {
        ZStack {
            background
            if let track = player.current {
                VStack(spacing: 22) {
                    HStack {
                        Button { dismiss() } label: {
                            Image(systemName: "chevron.down").font(.headline)
                                .frame(width: 40, height: 40).liquidGlassButton()
                        }
                        Spacer()
                        Text("正在播放").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                        Spacer()
                        Color.clear.frame(width: 40, height: 40)
                    }
                    Spacer(minLength: 0)
                    AsyncImage(url: track.coverURL) { $0.resizable().scaledToFill() }
                        placeholder: { ZStack { Color.white.opacity(0.15); Image(systemName: "music.note").font(.largeTitle).foregroundStyle(.white) } }
                        .frame(width: 300, height: 300)
                        .clipShape(RoundedRectangle(cornerRadius: 24))
                        .shadow(color: .black.opacity(0.45), radius: 30, y: 16)
                        .scaleEffect(player.isPlaying ? 1 : 0.94)
                        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: player.isPlaying)
                    VStack(spacing: 6) {
                        Text(track.name).font(.title2.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                        Text(track.artists).font(.body).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                        if !track.album.isEmpty {
                            Text(track.album).font(.caption).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                        }
                    }
                    if let e = player.errorText {
                        Text(e).font(.caption).foregroundStyle(.yellow).multilineTextAlignment(.center)
                    }
                    progress
                    controls(track: track)
                    // 自动进入但没出声时提示点一次；平时提示上滑换歌
                    Text(player.isPlaying || player.loading ? "上滑下一首 · 下滑上一首" : "点播放开始听歌 · 上滑下一首")
                        .font(.caption).foregroundStyle(.white.opacity(0.65))
                        .padding(.horizontal, 14).padding(.vertical, 7).liquidGlassButton()
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 28).padding(.top, 18).padding(.bottom, 30)
                .offset(y: dragOffset)
                .opacity(1 - min(abs(dragOffset) / 420, 0.45))
                .simultaneousGesture(swipeGesture)
            } else {
                Text("还没有在播的歌").foregroundStyle(.white)
            }
        }
        .onChange(of: player.current?.id) { liked = false }
    }

    /// 像刷短视频：上滑下一首、下滑上一首（纵向为主才触发，不抢进度条横拖）
    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { v in
                if abs(v.translation.height) > abs(v.translation.width) {
                    dragOffset = v.translation.height * 0.55
                }
            }
            .onEnded { v in
                let dy = v.translation.height
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { dragOffset = 0 }
                guard abs(dy) > 70, abs(dy) > abs(v.translation.width) else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                if dy < 0 { player.next() } else { player.previous() }
            }
    }

    private var background: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.35, green: 0.05, blue: 0.18), Color(red: 0.08, green: 0.04, blue: 0.14)],
                           startPoint: .top, endPoint: .bottom)
            if let url = player.current?.coverURL {
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                    .blur(radius: 60).opacity(0.65).scaleEffect(1.4)
            }
            Color.black.opacity(0.35)
            // 汽水气泡点缀
            ForEach(0..<14, id: \.self) { i in
                Circle().stroke(.white.opacity(0.14), lineWidth: 1)
                    .frame(width: CGFloat(8 + (i * 37) % 42))
                    .offset(x: CGFloat((i * 97) % 340 - 170), y: CGFloat((i * 151) % 700 - 350))
            }
        }.ignoresSafeArea()
    }

    private var progress: some View {
        let total = max(player.duration, 1)
        let value = scrubbing ?? player.currentTime
        return VStack(spacing: 6) {
            Slider(value: Binding(get: { value }, set: { scrubbing = $0 }), in: 0...total) { editing in
                if !editing, let v = scrubbing { player.seek(to: v); scrubbing = nil }
            }.tint(.white)
            HStack {
                Text(timeText(value)); Spacer(); Text("-" + timeText(max(total - value, 0)))
            }.font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
        }
    }

    private func controls(track: Track) -> some View {
        HStack(spacing: 26) {
            Button {
                liked.toggle()
                Task { try? await SodaAPI.shared.setLiked(trackID: track.id, on: liked) }
            } label: {
                Image(systemName: liked ? "heart.fill" : "heart")
                    .font(.title3).foregroundStyle(liked ? .pink : .white)
                    .frame(width: 52, height: 52).liquidGlassButton()
            }
            Button { player.previous() } label: {
                Image(systemName: "backward.fill").font(.title).foregroundStyle(.white)
                    .frame(width: 60, height: 60).liquidGlassButton()
            }
            Button { player.toggle() } label: {
                ZStack {
                    if player.loading { ProgressView().tint(.white) }
                    else { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.largeTitle) }
                }.foregroundStyle(.white).frame(width: 78, height: 78).liquidGlassButton()
            }
            Button { player.next() } label: {
                Image(systemName: "forward.fill").font(.title).foregroundStyle(.white)
                    .frame(width: 60, height: 60).liquidGlassButton()
            }
            Button { dismiss() } label: {
                Image(systemName: "list.bullet").font(.title3).foregroundStyle(.white)
                    .frame(width: 52, height: 52).liquidGlassButton()
            }
        }
    }

    private func timeText(_ s: Double) -> String {
        let t = Int(s.rounded()); return String(format: "%d:%02d", t / 60, t % 60)
    }
}
