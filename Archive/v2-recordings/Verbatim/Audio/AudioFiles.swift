import AVFoundation
import UniformTypeIdentifiers

enum AudioFiles {
    enum ImportError: LocalizedError {
        case unreadable

        var errorDescription: String? { "That file has no audio Verbatim can read." }
    }

    static func duration(of url: URL) -> Double {
        guard let file = try? AVAudioFile(forReading: url), file.processingFormat.sampleRate > 0 else { return 0 }
        return Double(file.length) / file.processingFormat.sampleRate
    }

    /// Audio files are copied as they are. Video (a Zoom or screen recording)
    /// has its soundtrack pulled out, so a 2 GB movie doesn't land in the library.
    static func importAudio(from source: URL, into folder: URL) async throws -> String {
        let ext = source.pathExtension.lowercased()
        let isVideo = UTType(filenameExtension: ext)?.conforms(to: .movie) ?? false
        if !isVideo, (try? AVAudioFile(forReading: source)) != nil {
            let name = "audio." + (ext.isEmpty ? "m4a" : ext)
            try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(name))
            return name
        }
        let asset = AVURLAsset(url: source)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw ImportError.unreadable
        }
        let name = "audio.m4a"
        export.outputURL = folder.appendingPathComponent(name)
        export.outputFileType = .m4a
        await export.export()
        guard export.status == .completed else { throw export.error ?? ImportError.unreadable }
        return name
    }

    /// PCM capture → AAC, same rate and channels. 64 kbit/s mono is
    /// transparent for speech.
    static func compress(_ source: URL, to target: URL) throws {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVEncoderBitRateKey: 64_000 * Int(format.channelCount),
        ]
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32_768) else {
            throw ImportError.unreadable
        }
        // The output file is finalised when it is released, at the end of this scope.
        let output = try AVAudioFile(
            forWriting: target, settings: settings, commonFormat: format.commonFormat,
            interleaved: format.isInterleaved)
        while input.framePosition < input.length {
            try input.read(into: buffer)
            if buffer.frameLength == 0 { break }
            try output.write(from: buffer)
        }
    }
}

enum CaptureSettings {
    /// 16-bit PCM in CAF. CAF can leave its data chunk's size open until the
    /// file is closed, so a capture cut off by a crash is still a valid file
    /// up to the last write (checked by Tools/logiccheck with a real SIGKILL).
    static func pcm(sampleRate: Double) -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
    }
}
