import AVFoundation
import FluidAudio
import Foundation
import Observation

/// Owns the on-device speech model: NVIDIA Parakeet Unified, streaming, as
/// Core ML via FluidAudio. After the one-time download nothing touches the
/// network; audio never leaves the phone and is never written anywhere.
@MainActor
@Observable
final class SpeechEngine {
    enum Phase: Equatable {
        case notInstalled
        case downloading(fraction: Double, detail: String)
        case loading
        case ready
        case failed(String)
    }

    private(set) var phase: Phase
    /// Set once the model has downloaded and loaded; from then on the app
    /// opens straight to listening and loads the model in the background.
    private(set) var isInstalled: Bool

    var isReady: Bool { phase == .ready }

    /// Parakeet Unified 0.6B, streaming, the 640 ms tier: 0.56 s chunks with
    /// 80 ms of look-ahead. Measured at real time on an M1 Pro (the iPhone 12's
    /// Neural Engine generation): words on screen a median 0.31 s after they
    /// end, 0.64 s at worst. FluidAudio measures the same WER as its 320 ms tier
    /// at under half the compute, which matters on a phone listening for an
    /// hour. English only.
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
    static let downloadSize = "610 MB"

    /// The recogniser holds one stream's state; `gate` keeps two stretches of
    /// listening (a pause still flushing, and the resume after it) apart.
    @ObservationIgnored private(set) var recogniser: StreamingUnifiedAsrManager?
    @ObservationIgnored let gate = RecogniserGate()
    @ObservationIgnored private var preparing: Task<Void, Never>?
    @ObservationIgnored private static let installedKey = "modelsInstalled.v2"

    init() {
        let installed = UserDefaults.standard.bool(forKey: Self.installedKey) || Demo.isOn
        isInstalled = installed
        phase = installed ? .loading : .notInstalled
        #if DEBUG
        if Demo.state == "failed" { phase = .failed("The Internet connection appears to be offline.") }
        #endif
    }

    /// Downloads the model if it's missing and loads it. Safe to call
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
        do {
            recogniser = try await Self.loadRecogniser { [weak self] p in
                Task { @MainActor [weak self] in self?.report(p) }
            }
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

    private func report(_ progress: DownloadProgress) {
        // Once installed, a reload only compiles; don't flash a download bar.
        guard !isInstalled else { return }
        let detail: String
        switch progress.phase {
        case .listing: detail = "Contacting Hugging Face"
        case .downloading(let done, let total): detail = "Downloading · file \(min(done + 1, total)) of \(total)"
        case .compiling: detail = "Optimizing for the Neural Engine"
        }
        phase = .downloading(fraction: min(max(progress.fractionCompleted, 0), 1), detail: detail)
    }

    /// Models don't belong in the user's iCloud backup — they can be
    /// downloaded again. Earlier versions also used Parakeet Ultra and the
    /// speaker models; those go.
    private static func tidyModelFolder() {
        for retired in [Repo.parakeetUltra, Repo.diarizer] {
            try? FileManager.default.removeItem(at: MLModelConfigurationUtils.defaultModelsDirectory(for: retired))
        }
        // …/Application Support/FluidAudio
        var url = MLModelConfigurationUtils.defaultModelsDirectory().deletingLastPathComponent()
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}

extension Piece {
    init(_ timing: TokenTiming) {
        self.init(text: timing.token, start: timing.startTime)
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
