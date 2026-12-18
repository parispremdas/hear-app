import AVFoundation

/// The phone's microphone, live, straight to the recogniser as 16 kHz mono.
/// Nothing is written anywhere.
@MainActor
final class Microphone {
    /// Loudness 0…1 of each buffer, for the level trace.
    var onLevel: ((Float) -> Void)?
    /// true when a call or another app takes the microphone, false when it's given back.
    var onInterruption: ((Bool) -> Void)?

    private let engine = AVAudioEngine()
    private var onBuffer: (@Sendable (AVAudioPCMBuffer) -> Void)?
    private var observers: [NSObjectProtocol] = []

    init() {
        // For the app's lifetime: the end of an interruption has to reach us
        // while we're paused because of it.
        observe()
    }

    static func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func start(onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws {
        let session = AVAudioSession.sharedInstance()
        // .record keeps the phone's own microphones even when AirPods are
        // connected: the phone is the thing pointed at the speaker.
        try session.setCategory(.record, mode: .default)
        try session.setActive(true)
        self.onBuffer = onBuffer
        try startEngine()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        onBuffer = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func startEngine() throws {
        guard let onBuffer else { return }
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        // One converter for the whole stretch, used only on the tap's thread.
        // nil format = the hardware's own; a route change can switch it, and
        // the converter follows.
        let converter = StreamConverter.speech()
        input.installTap(onBus: 0, bufferSize: 4096, format: nil) { [weak self] buffer, _ in
            guard let speech = try? converter.convert(buffer) else { return }
            onBuffer(speech)
            let level = Microphone.level(of: speech)
            Task { @MainActor [weak self] in self?.onLevel?(level) }
        }
        engine.prepare()
        try engine.start()
    }

    nonisolated private static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += data[i] * data[i] }
        let rms = (sum / Float(buffer.frameLength)).squareRoot()
        let db = 20 * log10(max(rms, 1e-6))
        return min(max((db + 55) / 50, 0), 1)  // −55 dB → 0, −5 dB → 1
    }

    private func observe() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let type = raw.flatMap(AVAudioSession.InterruptionType.init)
            MainActor.assumeIsolated {
                if type == .began { self?.onInterruption?(true) }
                if type == .ended { self?.onInterruption?(false) }
            }
        })
        // A route change (headset in or out) stops the engine and can change its format.
        observers.append(center.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.onBuffer != nil else { return }
                try? self.startEngine()
            }
        })
    }
}
