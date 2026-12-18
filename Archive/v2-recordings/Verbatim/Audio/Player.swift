import AVFoundation
import Observation

@MainActor
@Observable
final class Player {
    private(set) var isPlaying = false
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var rate: Float = 1

    static let rates: [Float] = [1, 1.5, 2]

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var url: URL?

    /// Loading the same file again is a no-op; a new file (the capture got
    /// compressed) keeps the position and play state.
    func load(_ url: URL) {
        guard url != self.url else { return }
        let resumeAt = currentTime
        let wasPlaying = isPlaying
        stopTimer()
        player?.stop()
        self.url = url
        player = try? AVAudioPlayer(contentsOf: url)
        player?.enableRate = true
        player?.rate = rate
        player?.prepareToPlay()
        duration = player?.duration ?? 0
        if resumeAt > 0 { seek(to: resumeAt) }
        if wasPlaying { play() }
    }

    func play(from time: TimeInterval? = nil) {
        guard let player else { return }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        if let time { seek(to: time) }
        player.play()
        isPlaying = true
        startTimer()
    }

    func pause() {
        player?.pause()
        isPlaying = false
        stopTimer()
        sync()
    }

    func toggle() {
        isPlaying ? pause() : play()
    }

    func seek(to time: TimeInterval) {
        guard let player else { return }
        player.currentTime = min(max(time, 0), player.duration)
        sync()
    }

    func skip(by seconds: TimeInterval) {
        seek(to: currentTime + seconds)
    }

    func cycleRate() {
        let next = Self.rates.firstIndex(of: rate).map { (Self.rates.index(after: $0)) % Self.rates.count } ?? 0
        rate = Self.rates[next]
        player?.rate = rate
    }

    func stop() {
        pause()
        player = nil
        url = nil
    }

    private func sync() {
        guard let player else { return }
        currentTime = player.currentTime
        if isPlaying, !player.isPlaying {  // reached the end
            isPlaying = false
            stopTimer()
        }
    }

    private func startTimer() {
        stopTimer()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync() }
        }
        // .common keeps it ticking while the transcript is being scrolled.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}
