import AVFoundation
import Observation

/// Captures the microphone to a PCM CAF file and hands every buffer to the
/// live transcriber. Keeps running with the screen locked (background audio)
/// and picks up again after a phone call.
@MainActor
@Observable
final class Recorder {
    private(set) var elapsed: TimeInterval = 0
    /// Recent loudness, 0…1, newest last — drives the level trace.
    private(set) var levels: [Float] = Array(repeating: 0, count: Recorder.levelCount)
    private(set) var isInterrupted = false

    static let levelCount = 48

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var writer: CaptureWriter?
    @ObservationIgnored private var onBuffer: (@Sendable (AVAudioPCMBuffer) -> Void)?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    static func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func start(writingTo url: URL, onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws {
        let session = AVAudioSession.sharedInstance()
        // .record keeps the phone's own microphones even when AirPods are
        // connected: a phone on the table hears the room, a headset hears you.
        try session.setCategory(.record, mode: .default)
        try session.setActive(true)

        let rate = engine.inputNode.outputFormat(forBus: 0).sampleRate
        writer = try CaptureWriter(url: url, sampleRate: rate > 0 ? rate : 48_000)
        self.onBuffer = onBuffer
        try startEngine()
        observe()
    }

    /// Returns the length captured, in seconds.
    func stop() -> TimeInterval {
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        let seconds = writer?.seconds ?? elapsed
        writer = nil  // releasing the AVAudioFile closes it
        onBuffer = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return seconds
    }

    private func startEngine() throws {
        guard let writer, let onBuffer else { return }
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        // nil format = the hardware's own; the writer converts if it differs
        // from the file (a route change can switch rate or channel count).
        input.installTap(onBus: 0, bufferSize: 4096, format: nil) { [weak self] buffer, _ in
            guard let mono = try? writer.write(buffer) else { return }
            onBuffer(mono)
            let level = Self.level(of: mono)
            let seconds = writer.seconds
            Task { @MainActor [weak self] in self?.tick(level: level, seconds: seconds) }
        }
        engine.prepare()
        try engine.start()
    }

    private func tick(level: Float, seconds: TimeInterval) {
        elapsed = seconds
        levels.removeFirst()
        levels.append(level)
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
            MainActor.assumeIsolated { self?.interruption(raw.flatMap(AVAudioSession.InterruptionType.init)) }
        })
        // A route change (headset in or out) stops the engine and can change its format.
        observers.append(center.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.restart() }
        })
    }

    private func interruption(_ type: AVAudioSession.InterruptionType?) {
        switch type {
        case .began:
            isInterrupted = true
        case .ended:
            restart()
        default:
            break
        }
    }

    private func restart() {
        guard writer != nil else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            try startEngine()
            isInterrupted = false
        } catch {
            isInterrupted = true
        }
    }
}

/// Writes on the audio thread. Owned by one tap at a time.
final class CaptureWriter: @unchecked Sendable {
    private let file: AVAudioFile
    private let converter: StreamConverter
    private var framesWritten: AVAudioFramePosition = 0

    init(url: URL, sampleRate: Double) throws {
        file = try AVAudioFile(
            forWriting: url, settings: CaptureSettings.pcm(sampleRate: sampleRate),
            commonFormat: .pcmFormatFloat32, interleaved: false)
        converter = StreamConverter(to: file.processingFormat)
    }

    var seconds: TimeInterval { Double(framesWritten) / file.processingFormat.sampleRate }

    /// Writes the buffer and returns it as the mono, file-rate copy that was
    /// written. The copy is the caller's to keep; the tap's own buffer is reused.
    /// A route change can switch the hardware's rate or channel count; the
    /// converter absorbs it, so the file stays one continuous format.
    func write(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        let mono = try converter.convert(buffer)
        try file.write(from: mono)
        framesWritten += AVAudioFramePosition(mono.frameLength)
        return mono
    }
}
