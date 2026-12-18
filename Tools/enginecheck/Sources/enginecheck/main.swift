// Runs Hear's caption pipeline on a Mac against an audio file: the app's own
// SpeechEngine, CaptionStream, StreamConverter and CaptionText (symlinked
// from Verbatim/), the real model. Halfway through it pauses and resumes,
// the way the Pause button does.
//
//   enginecheck <audio> [--real-time] [--reference script.txt]
//   VERBATIM_TIER=70_2_2 enginecheck …   try another Parakeet Unified latency tier
import AVFoundation
import Foundation

let args = CommandLine.arguments
guard args.count >= 2 else {
    print("usage: enginecheck <audio file> [--real-time] [--reference script.txt]")
    exit(2)
}
let url = URL(fileURLWithPath: args[1])
let realTime = args.contains("--real-time")
let reference = args.firstIndex(of: "--reference").flatMap { i in
    i + 1 < args.count ? try? String(contentsOfFile: args[i + 1], encoding: .utf8) : nil
}
let file = try AVAudioFile(forReading: url)
let seconds = Double(file.length) / file.processingFormat.sampleRate
print(String(format: "%@: %.1f s · tier %@ (%d ms)", url.lastPathComponent, seconds,
             SpeechEngine.streaming.contextSuffix, SpeechEngine.streaming.latencyMs))

let engine = SpeechEngine()
let loadStart = Date()
await engine.prepare()
guard engine.isReady else {
    print("Model failed to load: \(engine.phase)")
    exit(1)
}
print(String(format: "Model ready in %.1f s", Date().timeIntervalSince(loadStart)))

/// What the screen shows: the same rule as Captioner.show.
@MainActor
final class Screen {
    var captions = CaptionText()
    var lastStream = 0
    var delays: [Double] = []
    var flushes: [Double] = []

    func show(_ pieces: [Piece], from id: Int) {
        if id != lastStream {
            if !captions.isEmpty { captions.breakParagraph() }
            lastStream = id
        }
        captions.append(pieces)
    }
}
let screen = Screen()

/// One stretch of listening, fed the way Microphone feeds it: 4096-frame
/// buffers at the file's rate, through one StreamConverter.
@MainActor
func listen(_ id: Int, until end: AVAudioFramePosition, pace: Double) async throws {
    let stream = CaptionStream(engine: engine)
    let t0 = Date()
    stream.start(onListening: {}, onPieces: { pieces in
        screen.show(pieces, from: id)
        let now = Date().timeIntervalSince(t0) * pace
        // Piece times restart at zero each stretch, like the stream's own clock.
        screen.delays += pieces.map { now - $0.start }
    })
    let converter = StreamConverter.speech()
    let format = file.processingFormat
    var fed = 0.0
    while file.framePosition < end {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else { break }
        try file.read(into: buffer, frameCount: AVAudioFrameCount(min(4096, end - file.framePosition)))
        if buffer.frameLength == 0 { break }
        stream.append(try converter.convert(buffer))
        fed += Double(buffer.frameLength) / format.sampleRate
        let wait = fed / pace - Date().timeIntervalSince(t0)
        if wait > 0 { try await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
    }
    let paused = Date()
    await stream.finish()
    screen.flushes.append(Date().timeIntervalSince(paused))
}

let pace = realTime ? 1.0 : 8.0
try await listen(1, until: file.length / 2, pace: pace)  // Pause halfway…
try await listen(2, until: file.length, pace: pace)  // …and Resume.

print("\n" + screen.captions.text + "\n")
var problems: [String] = []
let words = screen.captions.text.split(whereSeparator: \.isWhitespace).count
print("\(words) words · \(screen.captions.paragraphs.count) paragraphs · Pause flushed the last words in "
      + screen.flushes.map { String(format: "%.2f s", $0) }.joined(separator: ", "))
if seconds > 5, words == 0 { problems.append("no words") }
if screen.captions.paragraphs.count < 2 { problems.append("no paragraph break at the pause") }

func tokens(_ s: String) -> [Substring] {
    s.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" }
}
/// Word error rate of `hypothesis` against `reference`.
func wordErrorRate(_ hypothesis: String, _ reference: String) -> Double {
    let h = tokens(hypothesis)
    let r = tokens(reference)
    guard !r.isEmpty else { return h.isEmpty ? 0 : 1 }
    var row = Array(0...h.count)
    for i in 1...r.count {
        var previous = row[0]
        row[0] = i
        for j in stride(from: 1, through: h.count, by: 1) {
            let current = row[j]
            row[j] = r[i - 1] == h[j - 1] ? previous : min(previous, row[j], row[j - 1]) + 1
            previous = current
        }
    }
    return Double(row[h.count]) / Double(r.count)
}
if let reference {
    let wer = wordErrorRate(screen.captions.text, reference)
    print(String(format: "Against the script: %.1f%% word error rate", wer * 100))
    if wer > 0.1 { problems.append("over 10% word errors against the script") }
}
if realTime {
    let d = screen.delays.sorted()
    func pct(_ q: Double) -> Double { d.isEmpty ? .nan : d[min(d.count - 1, Int(Double(d.count) * q))] }
    print(String(format: "Words reached the screen this long after the recogniser's timestamp: median %.2f s · p90 %.2f s · max %.2f s",
                 pct(0.5), pct(0.9), d.last ?? .nan))
}

if problems.isEmpty {
    print("\nenginecheck: OK")
} else {
    print("\nenginecheck: PROBLEMS\n- " + problems.joined(separator: "\n- "))
    exit(1)
}
