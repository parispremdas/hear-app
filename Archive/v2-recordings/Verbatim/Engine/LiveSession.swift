import AVFoundation
import FluidAudio
import Foundation
import Observation
import os

/// Live captions while recording. The recogniser streams: each word appears
/// well under a second after it's spoken, and the words it writes here, with
/// their timings, become the saved transcript once the speakers are added.
@MainActor
@Observable
final class LiveSession {
    private(set) var captions = CaptionText()
    /// False until the models are loaded and the recogniser is ours.
    private(set) var isListening = false

    @ObservationIgnored private let engine: SpeechEngine
    @ObservationIgnored private let feed: AsyncStream<AVAudioPCMBuffer>
    @ObservationIgnored private let feedInput: AsyncStream<AVAudioPCMBuffer>.Continuation
    @ObservationIgnored private let dropped = OSAllocatedUnfairLock(initialState: false)
    @ObservationIgnored private var worker: Task<[Piece]?, Never>?

    /// Audio held while the models load or if the recogniser falls behind —
    /// about 85 s of 4096-frame buffers. Past that the oldest is dropped:
    /// captions stay current, and the recording gets a full pass afterwards.
    static let slack = 1000

    init(engine: SpeechEngine) {
        self.engine = engine
        let (stream, input) = AsyncStream<AVAudioPCMBuffer>.makeStream(bufferingPolicy: .bufferingNewest(Self.slack))
        feed = stream
        feedInput = input
    }

    func start() {
        guard worker == nil else { return }
        worker = Task { [weak self, engine, feed] in
            await engine.prepare()
            guard let recogniser = engine.recogniser else { return nil }
            await engine.gate.acquire()
            var pieces: [Piece] = []
            var complete = true
            do {
                try await recogniser.reset()
                self?.isListening = true
                let converter = StreamConverter.speech()
                for await buffer in feed {
                    try await recogniser.appendAudio(try converter.convert(buffer))
                    try await recogniser.processBufferedAudio()
                    let new = await recogniser.consumeTokenTimings().map(Piece.init)
                    if !new.isEmpty {
                        pieces += new
                        self?.captions.append(new)
                    }
                }
                _ = try await recogniser.finish()
                let tail = await recogniser.consumeTokenTimings().map(Piece.init)
                pieces += tail
                self?.captions.append(tail)
            } catch {
                complete = false
            }
            try? await recogniser.reset()
            await engine.gate.release()
            self?.isListening = false
            return complete ? pieces : nil
        }
    }

    /// Called on the audio thread with a buffer the session may keep.
    nonisolated func append(_ buffer: AVAudioPCMBuffer) {
        if case .dropped = feedInput.yield(buffer) {
            dropped.withLock { $0 = true }
        }
    }

    struct Result {
        var text: String
        /// nil when the captions missed audio: the recording then gets a full pass.
        var words: [Word]?
    }

    /// Flushes the last of the audio and returns what was heard.
    func finish() async -> Result {
        feedInput.finish()
        let pieces = await worker?.value ?? nil
        let missed = dropped.withLock { $0 }
        return Result(
            text: captions.text,
            words: (pieces != nil && !missed) ? Pieces.words(from: pieces!) : nil)
    }
}
