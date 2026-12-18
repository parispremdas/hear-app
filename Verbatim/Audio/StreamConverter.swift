import AVFoundation

/// Converts a stream of buffers to one format with a single long-lived
/// AVAudioConverter. Converting each buffer on its own rounds every buffer's
/// length separately, and over an hour that drift would pull word timings
/// away from the audio they came from.
final class StreamConverter {
    let format: AVAudioFormat
    private var converter: AVAudioConverter?

    init(to format: AVAudioFormat) {
        self.format = format
    }

    /// 16 kHz mono float, what the speech models take without converting again.
    static func speech() -> StreamConverter {
        StreamConverter(to: AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!)
    }

    /// Returns a new buffer the caller may keep (the input may be reused by its owner).
    func convert(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        if buffer.format == format, converter == nil {
            return try copy(buffer)
        }
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
        }
        guard let converter else { throw ConversionError.unsupported }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            throw ConversionError.unsupported
        }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if supplied {
                // Not end of stream: the converter keeps its state for the next buffer.
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }
        if status == .error { throw error ?? ConversionError.unsupported }
        return out
    }

    private func copy(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        guard let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(buffer.frameLength, 1)) else {
            throw ConversionError.unsupported
        }
        copy.frameLength = buffer.frameLength
        let channels = Int(format.channelCount)
        let frames = Int(buffer.frameLength)
        if let src = buffer.floatChannelData, let dst = copy.floatChannelData {
            for c in 0..<channels { dst[c].update(from: src[c], count: frames) }
        } else if let src = buffer.int16ChannelData, let dst = copy.int16ChannelData {
            for c in 0..<channels { dst[c].update(from: src[c], count: frames) }
        } else {
            throw ConversionError.unsupported
        }
        return copy
    }

    enum ConversionError: Error { case unsupported }
}
