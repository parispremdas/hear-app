// Runs Verbatim's speech pipeline on a Mac against an audio file and checks
// what comes out. Everything here except this file is the app's own source.
//
//   enginecheck <audio>              full pass + live captions fed at 8× real time
//   enginecheck <audio> --latency    live captions fed at real time; measures caption delay
//   enginecheck <audio> --no-live    full pass only
//   VERBATIM_TIER=70_2_2 enginecheck …   try another Parakeet Unified latency tier
import AVFoundation
import Foundation

guard CommandLine.arguments.count >= 2 else {
    print("usage: enginecheck <audio file> [--latency | --no-live]")
    exit(2)
}
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let realTime = CommandLine.arguments.contains("--latency")
let runLive = !CommandLine.arguments.contains("--no-live")
let seconds = AudioFiles.duration(of: url)
guard seconds > 0 else {
    print("Can't read audio from \(url.path)")
    exit(2)
}
print("\(url.lastPathComponent): \(Format.clock(seconds)) · tier \(SpeechEngine.streaming.contextSuffix) (\(SpeechEngine.streaming.latencyMs) ms)")

// MARK: Models

let engine = SpeechEngine()
let loadStart = Date()
await engine.prepare()
guard engine.isReady else {
    print("Models failed to load: \(engine.phase)")
    exit(1)
}
print(String(format: "Models ready in %.1f s", Date().timeIntervalSince(loadStart)))

// MARK: Full pass (imports, and recordings whose captions missed audio)

let passStart = Date()
let (words, turns) = try await engine.transcribe(url) { _ in }
let passSeconds = Date().timeIntervalSince(passStart)
let transcript = TranscriptBuilder.build(words: words, turns: turns)

print("\n" + Exporter.plainText(title: url.lastPathComponent, date: Date(), duration: seconds, transcript: transcript))
print(String(
    format: "Full pass: %.1f s for %.0f s of audio (%.0f× real time) · %d words · %d diarizer turns · %d speakers · %d paragraphs",
    passSeconds, seconds, seconds / max(passSeconds, 0.001), words.count, turns.count,
    transcript.speakers.count, transcript.paragraphs.count))

if CommandLine.arguments.contains("--dump-words") {
    for w in words { print(String(format: "WORD %7.2f %7.2f %@", w.start, w.end, w.text)) }
    for t in turns { print(String(format: "TURN %7.2f %7.2f %@", t.start, t.end, t.speaker)) }
}

var problems: [String] = []
if seconds > 5, words.isEmpty { problems.append("no words recognised") }
if zip(words, words.dropFirst()).contains(where: { $0.start > $1.start + 1e-6 }) {
    problems.append("word timings out of order")
}
if words.contains(where: { $0.end < $0.start }) { problems.append("a word ends before it starts") }
if let last = words.last, last.end > seconds + 1 { problems.append("a word ends after the audio does") }
if turns.contains(where: { $0.end > seconds + 1 || $0.start < 0 }) { problems.append("a speaker turn outside the audio") }
if transcript.paragraphs.reduce(0, { $0 + $1.words.count }) != words.count {
    problems.append("paragraphs lost or duplicated words")
}
if !words.isEmpty, Exporter.srt(transcript: transcript).isEmpty { problems.append("empty subtitles") }

// MARK: Live captions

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

if runLive {
    // Fed the way the recorder feeds it: 4096-frame buffers at the file's own
    // rate. At real time (--latency) every word's first appearance is timed;
    // otherwise 8× so long files don't take long, which the 85 s buffer absorbs.
    let live = engine.makeLiveSession()
    live.start()
    let file = try AVAudioFile(forReading: url)
    let format = file.processingFormat
    let pace = realTime ? 1.0 : 8.0
    let t0 = Date()
    var shown: [Double] = []
    func observe() {
        let n = tokens(live.captions.text).count
        while shown.count < n { shown.append(Date().timeIntervalSince(t0)) }
    }
    var fed = 0.0
    while file.framePosition < file.length {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else { break }
        try file.read(into: buffer, frameCount: 4096)
        if buffer.frameLength == 0 { break }
        live.append(buffer)
        fed += Double(buffer.frameLength) / format.sampleRate
        while Date().timeIntervalSince(t0) < fed / pace {
            observe()
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
    let stoppedAt = Date().timeIntervalSince(t0)
    let heard = await live.finish()
    observe()
    let finishSeconds = Date().timeIntervalSince(t0) - stoppedAt

    print("\nLive captions:\n" + heard.text)
    let wer = wordErrorRate(heard.text, words.map(\.text).joined(separator: " "))
    print(String(format: "\nCaptions vs full pass: %.1f%% word difference · Stop took %.2f s to flush", wer * 100, finishSeconds))
    if wer > 0.05 { problems.append("captions disagree with the full pass on over 5% of words") }

    // The captions' words are what a recording keeps, so their timings must
    // line up with the file's.
    if let liveWords = heard.words {
        let pairs = zip(liveWords, words).filter { $0.text == $1.text }
        let drift = pairs.map { abs($0.start - $1.start) }
        let worst = drift.max() ?? 0
        print(String(format: "Caption words: %d (full pass %d) · start-time difference on matching words: mean %.3f s, max %.3f s",
                     liveWords.count, words.count, drift.reduce(0, +) / Double(max(drift.count, 1)), worst))
        if worst > 0.25 { problems.append("caption word timings drift from the file's") }
    } else {
        problems.append("captions reported missed audio")
    }

    if realTime {
        // One end time per counted token ("close-ups" counts as two).
        let ends = words.flatMap { w in Array(repeating: w.end, count: tokens(w.text).count) }
        let lags = zip(shown, ends).map { $0 - $1 }.sorted()
        func pct(_ p: Double) -> Double { lags.isEmpty ? .nan : lags[min(lags.count - 1, Int(Double(lags.count) * p))] }
        print(String(format: "Caption delay (shown − word end), %d words: median %.2f s · p90 %.2f s · max %.2f s",
                     lags.count, pct(0.5), pct(0.9), lags.last ?? .nan))
    }
}

if problems.isEmpty {
    print("\nenginecheck: OK")
} else {
    print("\nenginecheck: PROBLEMS\n- " + problems.joined(separator: "\n- "))
    exit(1)
}
