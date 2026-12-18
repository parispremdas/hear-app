import AVFoundation
import FluidAudio
import Foundation

// timingcheck <audio>... : Unified (streaming, 70_7_1) word starts minus Ultra (TDT) word starts.
func norm(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

let ultraModels = try await AsrModels.downloadAndLoad(version: .ultra)
let ultra = AsrManager(config: .default)
try await ultra.loadModels(ultraModels)
let unified = StreamingUnifiedAsrManager(config: UnifiedConfig(leftFrames: 70, chunkFrames: 7, rightFrames: 1))
try await unified.loadModels()
let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

var allLags: [Double] = []
for path in CommandLine.arguments.dropFirst() {
    let url = URL(fileURLWithPath: path)
    var state = TdtDecoderState.make(decoderLayers: await ultra.decoderLayerCount)
    let ref = buildWordTimings(from: try await ultra.transcribe(url, decoderState: &state).tokenTimings ?? [])

    let samples = try AudioConverter().resampleAudioFile(url)
    try await unified.reset()
    var tokens: [TokenTiming] = []
    var i = 0
    while i < samples.count {
        let n = min(16_000, samples.count - i)
        let buffer = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(n))!
        buffer.frameLength = AVAudioFrameCount(n)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress! + i, count: n) }
        try await unified.appendAudio(buffer)
        try await unified.processBufferedAudio()
        tokens += await unified.consumeTokenTimings()
        i += n
    }
    _ = try await unified.finish()
    tokens += await unified.consumeTokenTimings()
    let hyp = buildWordTimings(from: tokens)

    // Greedy in-order match on normalised text.
    var lags: [Double] = []
    var j = 0
    for w in ref {
        var k = j
        while k < min(hyp.count, j + 4), norm(hyp[k].word) != norm(w.word) { k += 1 }
        if k < hyp.count, norm(hyp[k].word) == norm(w.word) {
            lags.append(hyp[k].startTime - w.startTime)
            j = k + 1
        }
    }
    let s = lags.sorted()
    print(String(format: "%@: %d/%d words matched · lag median %.2f s · p10 %.2f · p90 %.2f",
                 url.lastPathComponent, lags.count, ref.count, s[s.count / 2], s[s.count / 10], s[s.count * 9 / 10]))
    allLags += lags
}
let s = allLags.sorted()
print(String(format: "ALL %d words: Unified starts later than Ultra by median %.2f s (p10 %.2f, p90 %.2f, mean %.2f)",
             s.count, s[s.count / 2], s[s.count / 10], s[s.count * 9 / 10], s.reduce(0, +) / Double(s.count)))
