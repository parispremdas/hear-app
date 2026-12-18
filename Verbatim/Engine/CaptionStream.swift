import AVFoundation
import FluidAudio
import Foundation

/// One unbroken stretch of listening: 16 kHz microphone buffers in, caption
/// pieces out. A pause ends the stretch, flushing its last words onto the
/// screen; resuming starts a new one.
@MainActor
final class CaptionStream {
    private let engine: SpeechEngine
    private let feed: AsyncStream<AVAudioPCMBuffer>
    private let input: AsyncStream<AVAudioPCMBuffer>.Continuation
    private var worker: Task<Void, Never>?

    /// Audio held while the model loads, or if the recogniser falls behind —
    /// about 85 s of the microphone's buffers. Past that the oldest goes, so
    /// the captions stay on what's being said now.
    static let slack = 1000

    init(engine: SpeechEngine) {
        self.engine = engine
        (feed, input) = AsyncStream<AVAudioPCMBuffer>.makeStream(bufferingPolicy: .bufferingNewest(Self.slack))
    }

    /// `onListening` runs once the recogniser is ours; `onPieces` each time
    /// words are decoded. Both on the main actor.
    func start(onListening: @escaping @MainActor () -> Void, onPieces: @escaping @MainActor ([Piece]) -> Void) {
        guard worker == nil else { return }
        worker = Task { [engine, feed] in
            await engine.prepare()
            guard let recogniser = engine.recogniser else { return }
            await engine.gate.acquire()
            do {
                try await recogniser.reset()
                onListening()
                for await buffer in feed {
                    try await recogniser.appendAudio(buffer)
                    try await recogniser.processBufferedAudio()
                    let new = await recogniser.consumeTokenTimings().map(Piece.init)
                    if !new.isEmpty { onPieces(new) }
                }
                if !Task.isCancelled {
                    // The last ~0.6 s is held back as look-ahead until told the stream has ended.
                    _ = try await recogniser.finish()
                    let tail = await recogniser.consumeTokenTimings().map(Piece.init)
                    if !tail.isEmpty { onPieces(tail) }
                }
            } catch {
                // A failed stretch just ends; the next Start or Resume gets a fresh one.
            }
            try? await recogniser.reset()
            await engine.gate.release()
        }
    }

    /// 16 kHz mono float, from the microphone's thread.
    nonisolated func append(_ buffer: AVAudioPCMBuffer) {
        input.yield(buffer)
    }

    /// Ends the stretch and waits for its last words.
    func finish() async {
        input.finish()
        await worker?.value
    }

    /// Ends the stretch now, dropping anything not yet decoded.
    func cancel() {
        input.finish()
        worker?.cancel()
    }
}
