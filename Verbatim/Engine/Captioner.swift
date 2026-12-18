import AVFoundation
import Foundation
import Observation

/// Listen, pause, stop. The conversation exists only on screen: Pause keeps
/// it (and stops listening) so it can be scrolled and read; Stop throws it away.
@MainActor
@Observable
final class Captioner {
    enum State: Equatable {
        case idle
        case listening
        case paused
    }

    private(set) var state: State = .idle
    private(set) var captions = CaptionText()
    /// Listening, but the model is still loading: captions will catch up.
    private(set) var isWarmingUp = false
    /// Recent loudness, 0…1, newest last.
    private(set) var levels: [Float] = Array(repeating: 0, count: 20)
    private(set) var problem: String?

    @ObservationIgnored private let engine: SpeechEngine
    @ObservationIgnored private let microphone = Microphone()
    @ObservationIgnored private var stream: CaptionStream?
    /// Each stretch of listening gets a number. Pieces from a stretch at or
    /// below `discardedThrough` belong to a conversation that was stopped.
    @ObservationIgnored private var streams = 0
    @ObservationIgnored private var discardedThrough = 0
    @ObservationIgnored private var lastStreamShown = 0
    /// Paused by the system (app left the screen, a phone call), not by the
    /// user — so it resumes by itself once the app is back on screen.
    @ObservationIgnored private var pausedBySystem = false
    /// Set by the app from the scene phase. The microphone can't start in the background.
    @ObservationIgnored var appIsActive = true

    init(engine: SpeechEngine) {
        self.engine = engine
        microphone.onLevel = { [weak self] level in
            guard let self, self.state == .listening else { return }
            self.levels.removeFirst()
            self.levels.append(level)
        }
        microphone.onInterruption = { [weak self] began in
            guard let self else { return }
            if began {
                self.pauseForSystem()
            } else {
                Task { await self.resumeAfterSystem() }
            }
        }
    }

    /// Start, or resume after a pause.
    func listen() async {
        guard state != .listening else { return }
        problem = nil
        guard await Microphone.requestPermission() else {
            problem = "Hear needs the microphone. Turn it on in Settings › Apps › Hear."
            return
        }
        guard state != .listening else { return }  // a second tap while the permission prompt was up

        streams += 1
        let id = streams
        let stream = CaptionStream(engine: engine)
        stream.start(
            onListening: { [weak self] in
                guard let self, self.streams == id else { return }
                self.isWarmingUp = false
            },
            onPieces: { [weak self] pieces in self?.show(pieces, from: id) })
        do {
            try microphone.start { buffer in stream.append(buffer) }
        } catch {
            stream.cancel()
            problem = "Couldn't start the microphone: \(error.localizedDescription)"
            return
        }
        self.stream = stream
        isWarmingUp = !engine.isReady
        state = .listening
    }

    /// Stops listening and keeps the conversation on screen. The last
    /// words still being decoded arrive a moment later.
    func pause() {
        guard state == .listening else { return }
        microphone.stop()
        state = .paused
        isWarmingUp = false
        levels = Array(repeating: 0, count: levels.count)
        let finishing = stream
        stream = nil
        Task { await finishing?.finish() }
    }

    /// Stops listening and throws the conversation away.
    func stop() {
        microphone.stop()
        stream?.cancel()
        stream = nil
        discardedThrough = streams
        captions = CaptionText()
        state = .idle
        isWarmingUp = false
        pausedBySystem = false
        problem = nil
        levels = Array(repeating: 0, count: levels.count)
    }

    func pauseForSystem() {
        guard state == .listening else { return }
        pausedBySystem = true
        pause()
    }

    func resumeAfterSystem() async {
        guard pausedBySystem, state == .paused, appIsActive else { return }
        pausedBySystem = false
        await listen()
    }

    #if DEBUG
    /// Sample captions for checking the layout (`-HearDemo listening|paused|idle|failed`),
    /// with no microphone and no model.
    func showDemo() {
        let script = [
            "Hello! How was the drive over? The traffic looked terrible this morning.",
            "It wasn't too bad. We left early and stopped for a coffee on the way.",
            "Lovely. Dinner is nearly ready, so come and sit down. Sam and Priya are on their way.",
            "Would you like a cup of tea while we wait? There's a fresh pot on the table.",
        ]
        var demo = CaptionText()
        var t = 0.0
        for paragraph in script {
            demo.append(paragraph.split(separator: " ").map { word in
                defer { t += 0.4 }
                return Piece(text: " " + word, start: t)
            })
            t += 2
        }
        captions = demo
        switch Demo.state {
        case "paused": state = .paused
        case "idle", "failed": state = .idle; captions = CaptionText()
        default: state = .listening
        }
        levels = (0..<levels.count).map { i in Float(0.25 + 0.6 * abs(sin(Double(i) * 0.7))) }
    }
    #endif

    private func show(_ pieces: [Piece], from id: Int) {
        guard id > discardedThrough else { return }
        // A new stretch after a pause starts its own paragraph. The recogniser
        // gate means an old stretch's last words always land before a new
        // stretch's first.
        if id != lastStreamShown {
            if !captions.isEmpty { captions.breakParagraph() }
            lastStreamShown = id
        }
        captions.append(pieces)
    }
}
