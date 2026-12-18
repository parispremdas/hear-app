import AVFoundation
import FluidAudio
import Foundation
import Observation

/// Owns the on-device models: NVIDIA Parakeet Unified (speech → text, streaming)
/// and the pyannote community-1 pipeline (who spoke when), both as Core ML via
/// FluidAudio. After the one-time download nothing touches the network; audio
/// never leaves the phone.
@MainActor
@Observable
final class SpeechEngine: Transcribing {
    enum Phase: Equatable {
        case notInstalled
        case downloading(fraction: Double, detail: String)
        case loading
        case ready
        case failed(String)
    }

    private(set) var phase: Phase
    /// Set once both model sets have downloaded and loaded; from then on the
    /// app goes straight to the library and loads the models in the background.
    private(set) var isInstalled: Bool

    var isReady: Bool { phase == .ready }

    /// Parakeet Unified 0.6B, streaming, the 640 ms tier: 0.56 s chunks with
    /// 80 ms of look-ahead. One model writes the live captions and the saved
    /// transcript, so what was read during the meeting is what gets kept.
    /// FluidAudio measures the same WER as its 320 ms tier at under half the
    /// compute, which matters on a phone running for an hour. English only.
    static let streaming: UnifiedConfig = {
        #if os(macOS)
        // Tools/enginecheck compares tiers: VERBATIM_TIER=70_2_2 etc.
        if let tier = ProcessInfo.processInfo.environment["VERBATIM_TIER"]?.split(separator: "_").compactMap({ Int($0) }),
           tier.count == 3
        {
            return UnifiedConfig(leftFrames: tier[0], chunkFrames: tier[1], rightFrames: tier[2])
        }
        #endif
        return UnifiedConfig(leftFrames: 70, chunkFrames: 7, rightFrames: 1)
    }()
    static let downloadSize = "630 MB"

    /// The recogniser holds one stream's state; `gate` keeps the live
    /// captions and a file pass from using it at the same time.
    @ObservationIgnored private(set) var recogniser: StreamingUnifiedAsrManager?
    @ObservationIgnored let gate = RecogniserGate()
    @ObservationIgnored private var diarizer: OfflineDiarizerManager?
    @ObservationIgnored private var preparing: Task<Void, Never>?
    @ObservationIgnored private static let installedKey = "modelsInstalled.v2"

    init() {
        let installed = UserDefaults.standard.bool(forKey: Self.installedKey)
        isInstalled = installed
        phase = installed ? .loading : .notInstalled
    }

    /// Downloads whatever is missing and loads everything. Safe to call
    /// repeatedly; concurrent calls share one load.
    func prepare() async {
        if isReady { return }
        if let preparing { return await preparing.value }
        let task = Task { await load() }
        preparing = task
        await task.value
        preparing = nil
    }

    private func load() async {
        phase = isInstalled ? .loading : .downloading(fraction: 0, detail: "Starting")
        let speechShare = 0.96  // of the bytes; the speaker models are ~22 MB
        do {
            let recogniser = try await Self.loadRecogniser { [weak self] p in
                Task { @MainActor [weak self] in self?.report(p, from: 0, span: speechShare) }
            }
            let diarizerModels = try await OfflineDiarizerModels.load(
                progressHandler: { [weak self] p in
                    Task { @MainActor [weak self] in self?.report(p, from: speechShare, span: 1 - speechShare) }
                })
            let diarizer = OfflineDiarizerManager(config: .default)
            diarizer.initialize(models: diarizerModels)

            self.recogniser = recogniser
            self.diarizer = diarizer
            Self.tidyModelFolder()
            UserDefaults.standard.set(true, forKey: Self.installedKey)
            isInstalled = true
            phase = .ready
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private static func loadRecogniser(
        progress: @escaping ProgressHandler
    ) async throws -> StreamingUnifiedAsrManager {
        let int8 = StreamingUnifiedAsrManager(config: streaming, encoderPrecision: .int8)
        do {
            try await int8.loadModels(to: nil, configuration: nil, progressHandler: progress)
            return int8
        } catch {
            // Some chips can't plan the int8 encoder at all (A16, FluidAudio
            // #828). Only then is the twice-as-large fp16 encoder worth fetching;
            // a failed download should just fail.
            let file = ModelNames.ParakeetUnified.streamingEncoderFile(
                precision: .int8, contextSuffix: streaming.contextSuffix)
            let folder = MLModelConfigurationUtils.defaultModelsDirectory(for: .parakeetUnified)
            guard FileManager.default.fileExists(atPath: folder.appendingPathComponent(file).path) else { throw error }
            let fp16 = StreamingUnifiedAsrManager(config: streaming, encoderPrecision: .fp16)
            try await fp16.loadModels(to: nil, configuration: nil, progressHandler: progress)
            return fp16
        }
    }

    private func report(_ progress: DownloadProgress, from base: Double, span: Double) {
        // Once installed, a reload only compiles; don't flash a download bar.
        guard !isInstalled else { return }
        let detail: String
        switch progress.phase {
        case .listing: detail = "Contacting Hugging Face"
        case .downloading(let done, let total): detail = "Downloading · file \(min(done + 1, total)) of \(total)"
        case .compiling: detail = "Optimising for the Neural Engine"
        }
        phase = .downloading(fraction: base + span * min(max(progress.fractionCompleted, 0), 1), detail: detail)
    }

    /// Models don't belong in the user's iCloud backup — they can be
    /// downloaded again. Version 1 used Parakeet Ultra; its 600 MB goes.
    private static func tidyModelFolder() {
        try? FileManager.default.removeItem(at: MLModelConfigurationUtils.defaultModelsDirectory(for: .parakeetUltra))
        // …/Application Support/FluidAudio
        var url = MLModelConfigurationUtils.defaultModelsDirectory().deletingLastPathComponent()
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    // MARK: Transcribing

    enum EngineError: LocalizedError {
        case notReady

        var errorDescription: String? { "The speech models aren't loaded yet." }
    }

    /// The full pass, for imported files and for recordings whose live
    /// captions missed audio: the file through the recogniser, then the diarizer.
    func transcribe(
        _ url: URL, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> (words: [Word], turns: [SpeakerTurn]) {
        guard let recogniser else { throw EngineError.notReady }
        let words = try await Self.recognise(url, with: recogniser, gate: gate) { progress(0.7 * $0) }
        // Nothing was said, so there's nobody to tell apart.
        guard !words.isEmpty else { return ([], []) }
        let turns = try await diarize(url) { progress(0.7 + 0.3 * $0) }
        return (words, turns)
    }

    /// Who spoke when. If the diarizer fails, the words are still worth
    /// having: the transcript comes back as one voice, which the user can
    /// split by hand.
    func diarize(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> [SpeakerTurn] {
        guard let diarizer else { throw EngineError.notReady }
        let result = try? await diarizer.process(url) { done, total in
            progress(Double(done) / Double(max(total, 1)))
        }
        try Task.checkCancellation()
        progress(1)
        return (result?.segments ?? []).map {
            SpeakerTurn(speaker: $0.speakerId, start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds))
        }
    }

    /// Streams a file through the recogniser a second at a time, off the main
    /// thread. Gives the recogniser up at the next second if cancelled — the
    /// live captions take priority when a recording starts.
    nonisolated private static func recognise(
        _ url: URL, with recogniser: StreamingUnifiedAsrManager, gate: RecogniserGate,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> [Word] {
        await gate.acquire()
        do {
            try await recogniser.reset()
            let file = try AVAudioFile(forReading: url)
            let converter = StreamConverter.speech()
            let block = AVAudioFrameCount(max(file.processingFormat.sampleRate, 1))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: block) else {
                throw StreamConverter.ConversionError.unsupported
            }
            var pieces: [Piece] = []
            while file.framePosition < file.length {
                try Task.checkCancellation()
                try file.read(into: buffer, frameCount: block)
                if buffer.frameLength == 0 { break }
                try await recogniser.appendAudio(try converter.convert(buffer))
                try await recogniser.processBufferedAudio()
                pieces += await recogniser.consumeTokenTimings().map(Piece.init)
                progress(Double(file.framePosition) / Double(max(file.length, 1)))
            }
            _ = try await recogniser.finish()
            pieces += await recogniser.consumeTokenTimings().map(Piece.init)
            try await recogniser.reset()
            await gate.release()
            return Pieces.words(from: pieces)
        } catch {
            try? await recogniser.reset()
            await gate.release()
            throw error
        }
    }

    /// Live captions for a recording. Created before the models are ready if
    /// need be: it buffers audio and catches up once they are.
    func makeLiveSession() -> LiveSession {
        LiveSession(engine: self)
    }
}

extension Piece {
    /// The streaming recogniser stamps a token when it emits it, which is a
    /// median 0.32 s after the word starts (Tools/enginecheck timingcheck: 291
    /// words of real and synthetic speech against Parakeet TDT, p10 0.24 s,
    /// p90 0.56 s). Taking it off keeps words inside their speaker's turn and
    /// makes tap-to-play start at the word, not after it.
    static let emissionLag = 0.32

    init(_ timing: TokenTiming) {
        self.init(
            text: timing.token,
            start: max(0, timing.startTime - Self.emissionLag),
            end: max(0, timing.endTime - Self.emissionLag))
    }
}

/// One user of the recogniser at a time, first come first served.
actor RecogniserGate {
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if busy {
            await withCheckedContinuation { waiting.append($0) }  // handed over by release()
        } else {
            busy = true
        }
    }

    func release() {
        if waiting.isEmpty {
            busy = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}
