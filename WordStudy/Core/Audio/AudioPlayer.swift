import AVFoundation
import Foundation
import MediaPlayer
import Observation

/// 听力播放器。全局一个，切到别的页面、锁屏后继续播放。
@MainActor
@Observable
final class AudioPlayer: NSObject {
    static let shared = AudioPlayer()

    private(set) var itemId: UUID?
    private(set) var title = ""
    private(set) var isPlaying = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var rate: Double = 1
    /// AB 复读的两端，nil 表示未设置。
    private(set) var pointA: Double?
    private(set) var pointB: Double?
    private(set) var loadError: String?

    private var player: AVAudioPlayer?
    private var timer: Timer?
    /// 播放位置变化时通知外面保存（节流）。
    var onPositionSave: ((UUID, Double) -> Void)?
    private var lastSaved: Date = .distantPast

    static let rates: [Double] = [0.5, 0.75, 0.9, 1.0, 1.1, 1.25, 1.5, 2.0]

    override private init() {
        super.init()
        setupRemoteCommands()
    }

    // MARK: - 载入

    func load(id: UUID, url: URL, title: String, startAt: Double, rate: Double) {
        if itemId == id, player != nil { return }
        stop()
        do {
            let p = try AVAudioPlayer(contentsOf: url)
            p.enableRate = true
            p.rate = Float(rate)
            p.delegate = self
            p.prepareToPlay()
            p.currentTime = min(max(0, startAt), max(0, p.duration - 1))
            player = p
            itemId = id
            self.title = title
            duration = p.duration
            currentTime = p.currentTime
            self.rate = rate
            pointA = nil
            pointB = nil
            loadError = nil
            updateNowPlaying()
        } catch {
            loadError = "音频无法播放：\(error.localizedDescription)"
        }
    }

    func stop() {
        savePosition(force: true)
        player?.stop()
        player = nil
        itemId = nil
        isPlaying = false
        timer?.invalidate()
        timer = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - 控制

    func togglePlay() { isPlaying ? pause() : play() }

    func play() {
        guard let player else { return }
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .spokenAudio)
        try? s.setActive(true)
        player.play()
        isPlaying = true
        startTimer()
        updateNowPlaying()
    }

    func pause() {
        player?.pause()
        isPlaying = false
        timer?.invalidate()
        timer = nil
        tick()
        savePosition(force: true)
        updateNowPlaying()
    }

    func seek(to t: Double) {
        guard let player else { return }
        player.currentTime = min(max(0, t), player.duration)
        currentTime = player.currentTime
        updateNowPlaying()
    }

    func skip(_ delta: Double) { seek(to: currentTime + delta) }

    func setRate(_ r: Double) {
        rate = r
        player?.rate = Float(r)
        updateNowPlaying()
    }

    /// 依次：设 A → 设 B（开始复读）→ 清除。
    func cycleAB() {
        if pointA == nil {
            pointA = currentTime
        } else if pointB == nil {
            let a = pointA!
            if currentTime > a + 0.5 {
                pointB = currentTime
                seek(to: a)
            } else {
                pointA = currentTime
            }
        } else {
            pointA = nil
            pointB = nil
        }
    }

    func clearAB() {
        pointA = nil
        pointB = nil
    }

    // MARK: - 内部

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard let player else { return }
        currentTime = player.currentTime
        if let a = pointA, let b = pointB, currentTime >= b {
            player.currentTime = a
            currentTime = a
        }
        savePosition(force: false)
    }

    private func savePosition(force: Bool) {
        guard let id = itemId else { return }
        if force || Date.now.timeIntervalSince(lastSaved) > 5 {
            lastSaved = .now
            onPositionSave?(id, currentTime)
        }
    }

    private func updateNowPlaying() {
        guard player != nil else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? rate : 0,
        ]
    }

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.play() }
            return .success
        }
        c.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlay() }
            return .success
        }
        c.skipBackwardCommand.preferredIntervals = [5]
        c.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(-5) }
            return .success
        }
        c.skipForwardCommand.preferredIntervals = [5]
        c.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(5) }
            return .success
        }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let t = e.positionTime
            Task { @MainActor in self?.seek(to: t) }
            return .success
        }
    }
}

extension AudioPlayer: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.isPlaying = false
            self.timer?.invalidate()
            self.timer = nil
            self.currentTime = 0
            self.player?.currentTime = 0
            self.savePosition(force: true)
            self.updateNowPlaying()
        }
    }
}
