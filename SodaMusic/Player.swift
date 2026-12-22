import Foundation
import AVFoundation
import MediaPlayer

@MainActor
final class Player: ObservableObject {
    @Published var queue: [Track] = []
    @Published var index = 0
    @Published var isPlaying = false
    @Published var errorText: String?
    @Published var loading = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    private var timeObserver: Any?
    private var avPlayer: AVPlayer?
    private var endObserver: NSObjectProtocol?

    var current: Track? { queue.indices.contains(index) ? queue[index] : nil }

    override init() {
        super.init()
        // 锁屏/耳机远程控制（最新标准：MPRemoteCommandCenter）
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in Task { @MainActor in if self?.isPlaying == false { self?.toggle() } }; return .success }
        center.pauseCommand.addTarget { [weak self] _ in Task { @MainActor in if self?.isPlaying == true { self?.toggle() } }; return .success }
        center.nextTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.next() }; return .success }
        center.previousTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.previous() }; return .success }
    }

    func play(queue: [Track], startAt: Int) {
        self.queue = queue; index = startAt
        Task { await loadCurrent() }
    }
    func next() { guard index + 1 < queue.count else { return }; index += 1; Task { await loadCurrent() } }
    func previous() { guard index > 0 else { return }; index -= 1; Task { await loadCurrent() } }
    func seek(to seconds: Double) {
        avPlayer?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        currentTime = seconds
    }
    func toggle() {
        guard let avPlayer else { return }
        if isPlaying { avPlayer.pause() } else { avPlayer.play() }
        isPlaying.toggle()
        updateNowPlaying()
    }

    private func loadCurrent() async {
        guard let track = current else { return }
        loading = true; errorText = nil
        defer { loading = false }
        do {
            let playback = try await SodaAPI.shared.playback(track: track)
            if playback.isTrial {
                errorText = "这首歌当前只给试听片段（账号权限/版权），已跳过"
                next(); return
            }
            if playback.encrypted {
                // CENC 加密音频：需下载后用内容密钥 AES-CTR 解密样本再播放，原型暂未实现（见 README 卡点）
                errorText = "这首歌是会员加密音频，原型暂不能播，已跳过"
                next(); return
            }
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
            var headers = ["User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120 Safari/537.36"]
            headers["Referer"] = "https://api.qishui.com/"
            let asset = AVURLAsset(url: playback.url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
            let item = AVPlayerItem(asset: asset)
            if let timeObserver { avPlayer?.removeTimeObserver(timeObserver); self.timeObserver = nil }
            avPlayer = AVPlayer(playerItem: item)
            if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.next() }
            }
            duration = Double(track.durationMs) / 1000
            currentTime = 0
            timeObserver = avPlayer?.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
                Task { @MainActor in self?.currentTime = t.seconds }
            }
            avPlayer?.play(); isPlaying = true
            updateNowPlaying()
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? "播放失败"
            isPlaying = false
        }
    }

    private func updateNowPlaying() {
        guard let track = current else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: track.name,
            MPMediaItemPropertyArtist: track.artists,
            MPMediaItemPropertyPlaybackDuration: Double(track.durationMs) / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
    }
}
