// The slice of FluidAudio 0.17.7's public API that Verbatim calls, declarations
// copied from the tagged source, bodies stubbed. It lets the app type-check
// against an older Xcode that can't build the real package (swift-tools 6.0).
// It proves the calls match these signatures — not that the signatures match
// the package; re-copy them if the pinned version changes.
import AVFoundation
import CoreML
import Foundation

public enum DownloadPhase: Sendable {
    case listing
    case downloading(completedFiles: Int, totalFiles: Int)
    case compiling(modelName: String)
}

public struct DownloadProgress: Sendable {
    public let fractionCompleted: Double
    public let phase: DownloadPhase
    public init(fractionCompleted: Double, phase: DownloadPhase) {
        self.fractionCompleted = fractionCompleted
        self.phase = phase
    }
}

public typealias ProgressHandler = @Sendable (DownloadProgress) -> Void

public enum AsrModelVersion: Sendable { case v2, v3, redux, ultra, phonon2, tdtCtc110m, tdtJa }
public enum ParakeetEncoderPrecision: String, Sendable, CaseIterable { case int8 }
public enum Language: String, Sendable, CaseIterable { case english = "en" }
public enum AudioSource: Sendable { case microphone, system }

public struct AsrModels: Sendable {
    public let encoder: MLModel?
    public static func downloadAndLoad(
        to directory: URL? = nil,
        configuration: MLModelConfiguration? = nil,
        version: AsrModelVersion = .v3,
        encoderPrecision: ParakeetEncoderPrecision = .int8,
        encoderComputeUnits: MLComputeUnits? = nil,
        progressHandler: ProgressHandler? = nil
    ) async throws -> AsrModels { fatalError() }
}

public struct ASRConfig: Sendable {
    public static let `default` = ASRConfig()
}

public struct TdtDecoderState: Sendable {
    public static func make(decoderLayers: Int = 2) -> TdtDecoderState { fatalError() }
}

public struct TokenTiming: Codable, Sendable {
    public let token: String
    public let tokenId: Int
    public let startTime: TimeInterval
    public let endTime: TimeInterval
    public let confidence: Float
}

public struct WordTiming: Codable, Sendable {
    public let word: String
    public let startTime: TimeInterval
    public let endTime: TimeInterval
}

public func buildWordTimings(from tokenTimings: [TokenTiming]) -> [WordTiming] { fatalError() }

public struct ASRResult: Codable, Sendable {
    public let text: String
    public let confidence: Float
    public let duration: TimeInterval
    public let processingTime: TimeInterval
    public let tokenTimings: [TokenTiming]?
}

public actor AsrManager {
    public init(config: ASRConfig = .default, models: AsrModels? = nil) {}
    public var decoderLayerCount: Int { 2 }
    public var transcriptionProgressStream: AsyncThrowingStream<Double, Error> {
        get async { fatalError() }
    }
    public func loadModels(_ models: AsrModels) async throws {}
    public func cleanup() {}
    public func transcribe(
        _ audioBuffer: AVAudioPCMBuffer, decoderState: inout TdtDecoderState, language: Language? = nil
    ) async throws -> ASRResult { fatalError() }
    public func transcribe(
        _ url: URL, decoderState: inout TdtDecoderState, language: Language? = nil
    ) async throws -> ASRResult { fatalError() }
    public func transcribe(
        _ audioSamples: [Float], decoderState: inout TdtDecoderState, language: Language? = nil
    ) async throws -> ASRResult { fatalError() }
}

public struct SlidingWindowAsrConfig: Sendable {
    public static let `default` = SlidingWindowAsrConfig()
    public static let streaming = SlidingWindowAsrConfig()
}

public struct SlidingWindowTranscriptionUpdate: Sendable {
    public let text: String
    public let isConfirmed: Bool
    public let confidence: Float
    public let timestamp: Date
    public let tokenIds: [Int]
    public let tokenTimings: [TokenTiming]
}

public actor SlidingWindowAsrManager {
    public private(set) var volatileTranscript: String = ""
    public private(set) var confirmedTranscript: String = ""
    public init(config: SlidingWindowAsrConfig = .default) {}
    public func loadModels(_ models: AsrModels) async throws {}
    public func startStreaming(source: AudioSource = .microphone) async throws {}
    public func streamAudio(_ buffer: AVAudioPCMBuffer) {}
    public var transcriptionUpdates: AsyncStream<SlidingWindowTranscriptionUpdate> { fatalError() }
    public func finish() async throws -> String { fatalError() }
    public func reset() async throws {}
    public func cleanup() async {}
    public func cancel() async {}
}

public struct OfflineDiarizerModels: Sendable {
    public let segmentationModel: MLModel
    public static func load(
        from directory: URL? = nil,
        configuration: MLModelConfiguration? = nil,
        progressHandler: ProgressHandler? = nil
    ) async throws -> OfflineDiarizerModels { fatalError() }
}

public struct OfflineDiarizerConfig: Sendable {
    public static var `default`: OfflineDiarizerConfig { fatalError() }
}

public struct TimedSpeakerSegment: Sendable, Identifiable {
    public let id = UUID()
    public let speakerId: String
    public let embedding: [Float]
    public let startTimeSeconds: Float
    public let endTimeSeconds: Float
    public let qualityScore: Float
}

public struct DiarizationResult: Sendable {
    public let segments: [TimedSpeakerSegment]
    public let speakerDatabase: [String: [Float]]?
}

@available(macOS 14.0, iOS 17.0, *)
public final class OfflineDiarizerManager {
    public init(config: OfflineDiarizerConfig = .default) {}
    public func initialize(models: OfflineDiarizerModels) {}
    public func prepareModels(
        directory: URL? = nil, configuration: MLModelConfiguration? = nil, forceRedownload: Bool = false
    ) async throws {}
    public func process(
        audio: [Float], progressCallback: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws -> DiarizationResult { fatalError() }
    public func process(
        _ url: URL, progressCallback: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws -> DiarizationResult { fatalError() }
}
