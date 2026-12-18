// Builds the app's platform-independent code on macOS and checks it.
// Run: Tools/logiccheck/run.sh
import AVFoundation
import Foundation

var failures = 0
var checks = 0

@MainActor
func check(_ condition: @autoclosure () -> Bool, _ message: String, line: Int = #line) {
    checks += 1
    if !condition() {
        failures += 1
        print("FAIL line \(line): \(message)")
    }
}

func w(_ text: String, _ start: Double, _ end: Double) -> Word { Word(text: text, start: start, end: end) }
func t(_ speaker: String, _ start: Double, _ end: Double) -> SpeakerTurn {
    SpeakerTurn(speaker: speaker, start: start, end: end)
}

// MARK: - Child mode: write audio, then die without closing the file

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--write-and-die" {
    let url = URL(fileURLWithPath: CommandLine.arguments[2])
    let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    let file = try! AVAudioFile(
        forWriting: url, settings: CaptureSettings.pcm(sampleRate: 48_000),
        commonFormat: .pcmFormatFloat32, interleaved: false)
    let buffer = sine(format: format, seconds: 0.5)
    for _ in 0..<6 { try! file.write(from: buffer) }  // 3 s
    kill(getpid(), SIGKILL)
}

func sine(format: AVAudioFormat, seconds: Double) -> AVAudioPCMBuffer {
    let frames = AVAudioFrameCount(seconds * format.sampleRate)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
    buffer.frameLength = frames
    let data = buffer.floatChannelData![0]
    for i in 0..<Int(frames) { data[i] = 0.3 * sinf(Float(i) * 2 * .pi * 220 / Float(format.sampleRate)) }
    return buffer
}

// MARK: - Speaker assignment

do {
    let words = [w("Hello", 0.0, 0.4), w("there.", 0.5, 0.9), w("Hi,", 1.5, 1.8), w("how", 1.9, 2.0), w("are", 2.1, 2.2), w("you?", 2.3, 2.6)]
    let turns = [t("S7", 0.0, 1.2), t("S2", 1.4, 3.0)]
    check(TranscriptBuilder.assignSpeakers(words: words, turns: turns) == [1, 1, 2, 2, 2, 2], "two clean turns")
    // Whoever talks first is Speaker 1, whatever the diarizer called them.
    let swapped = [t("B", 0.0, 1.2), t("A", 1.4, 3.0)]
    check(TranscriptBuilder.assignSpeakers(words: words, turns: swapped) == [1, 1, 2, 2, 2, 2], "numbered by first speech")
    check(TranscriptBuilder.assignSpeakers(words: words, turns: []) == [1, 1, 1, 1, 1, 1], "no turns → one voice")
    check(TranscriptBuilder.assignSpeakers(words: [], turns: turns) == [], "no words")
}

do {
    // "Hi," falls in a diarizer gap (1.2–1.4 is the gap, word 1.25–1.35): nearer to the next word.
    let words = [w("one", 0.0, 0.3), w("two.", 0.4, 0.7), w("Hi,", 1.25, 1.35), w("yes", 1.5, 1.7)]
    let turns = [t("A", 0.0, 0.8), t("B", 1.4, 2.0)]
    let got = TranscriptBuilder.assignSpeakers(words: words, turns: turns)
    check(got == [1, 1, 2, 2], "gap word takes nearer neighbour, got \(got)")
}

do {
    // Turn edge clips a word: "and" is 70% in B's turn but sandwiched by A
    // and weak in B (30% overlap)? Construct: "and" 1.0–2.0, B turn 1.7–1.9.
    let words = [w("so", 0.0, 0.5), w("and", 1.0, 2.0), w("then", 2.1, 2.5)]
    let turns = [t("A", 0.0, 1.6), t("B", 1.7, 1.9), t("A", 2.0, 3.0)]
    // A covers 0.6 of "and", B 0.2 → A wins on overlap anyway.
    check(TranscriptBuilder.assignSpeakers(words: words, turns: turns) == [1, 1, 1], "max overlap")
    // Now B is the only turn touching "and", for 30% of it: absorbed into A.
    let turns2 = [t("A", 0.0, 0.9), t("B", 1.7, 2.05), t("A", 2.05, 3.0)]
    check(TranscriptBuilder.assignSpeakers(words: words, turns: turns2) == [1, 1, 1], "weak sandwiched word absorbed")
    // A real interjection — fully inside B — survives.
    let words3 = [w("so", 0.0, 0.5), w("Right.", 1.0, 1.4), w("then", 2.1, 2.5)]
    let turns3 = [t("A", 0.0, 0.9), t("B", 0.95, 1.5), t("A", 2.0, 3.0)]
    check(TranscriptBuilder.assignSpeakers(words: words3, turns: turns3) == [1, 2, 1], "interjection kept")
}

do {
    // Zero-length tokens and overlapping turns (crosstalk).
    let words = [w("a", 1.0, 1.0), w("b", 2.5, 2.5)]
    let turns = [t("A", 0.0, 3.0), t("B", 2.0, 2.8)]
    // Both turns contain 2.5; equal overlap (1) — first found (A) is kept.
    check(TranscriptBuilder.assignSpeakers(words: words, turns: turns) == [1, 1], "zero-length tokens")
    // A long early turn overlapping later ones must not be skipped by the scan.
    let words2 = [w("x", 0.5, 0.6), w("y", 5.0, 5.2), w("z", 9.0, 9.5)]
    let turns2 = [t("A", 0.0, 10.0), t("B", 4.9, 5.3), t("C", 8.0, 8.5)]
    let got2 = TranscriptBuilder.assignSpeakers(words: words2, turns: turns2)
    check(got2 == [1, 1, 1], "long turn stays a candidate, got \(got2)")
}

// MARK: - Paragraphs

do {
    let words = [w("One.", 0, 1), w("Two.", 1.2, 2), w("Three", 5, 6), w("four.", 6.1, 7)]
    let ps = TranscriptBuilder.paragraphs(words: words, speakers: [1, 1, 1, 1])
    check(ps.count == 2 && ps[0].text == "One. Two." && ps[1].text == "Three four.", "pause after a sentence breaks")
    check(ps[1].start == 5 && ps[1].end == 7 && ps[1].id == 1, "paragraph span and id")

    let mid = [w("and", 0, 1), w("then", 7, 8)]
    check(TranscriptBuilder.paragraphs(words: mid, speakers: [1, 1]).count == 2, "long silence breaks mid-sentence")
    let short = [w("and", 0, 1), w("then", 3, 4)]
    check(TranscriptBuilder.paragraphs(words: short, speakers: [1, 1]).count == 1, "short mid-sentence pause doesn't")

    var mono: [Word] = []
    for i in 0..<60 { mono.append(w(i % 10 == 9 ? "end." : "word", Double(i), Double(i) + 0.9)) }
    let monoPs = TranscriptBuilder.paragraphs(words: mono, speakers: Array(repeating: 1, count: 60))
    // Sentence ends at 9.9 s, 19.9 s… — 39.9 s is short of 40, so the break comes at 49.9 s.
    check(monoPs.map { $0.words.count } == [50, 10], "soft length breaks at the first sentence end past 40 s, got \(monoPs.map { $0.words.count })")

    var run: [Word] = []
    for i in 0..<300 { run.append(w("word", Double(i), Double(i) + 0.9)) }
    let runPs = TranscriptBuilder.paragraphs(words: run, speakers: Array(repeating: 1, count: 300))
    check(runPs.allSatisfy { $0.end - $0.start < 122 } && runPs.count == 3, "hard cap without punctuation, got \(runPs.count)")

    let turns = TranscriptBuilder.paragraphs(words: [w("Hi.", 0, 1), w("Hey.", 1.1, 2)], speakers: [1, 2])
    check(turns.count == 2 && turns[1].speaker == 2, "speaker change breaks")

    check(TranscriptBuilder.endsSentence("done.\"") && TranscriptBuilder.endsSentence("really?")
          && !TranscriptBuilder.endsSentence("e.g") && !TranscriptBuilder.endsSentence(""), "sentence ends")
}

// MARK: - Transcript editing

func sample() -> Transcript {
    let words = [w("Hello.", 0, 1), w("Hi.", 1.2, 2), w("Ready?", 2.2, 3), w("Yes.", 3.2, 4)]
    return TranscriptBuilder.build(words: words, turns: [t("A", 0, 1.1), t("B", 1.1, 2.1), t("C", 2.1, 3.1), t("B", 3.1, 4.1)])
}

do {
    var tr = sample()
    check(tr.paragraphs.map(\.speaker) == [1, 2, 3, 2] && tr.speakers.map(\.id) == [1, 2, 3], "built")
    tr.rename(speaker: 2, to: "  Sam ")
    check(tr.speaker(2).displayName == "Sam" && tr.speaker(1).displayName == "Speaker 1", "rename trims")
    // Diarizer split Sam into two voices; naming the second "sam" merges them.
    tr.rename(speaker: 3, to: "sam")
    check(tr.speakers.map(\.id) == [1, 2], "rename to existing name merges, got \(tr.speakers)")
    check(tr.paragraphs.count == 2 && tr.paragraphs[1].text == "Hi. Ready? Yes.", "merged neighbours reflow into one paragraph")
    tr.rename(speaker: 2, to: "")
    check(tr.speaker(2).name == nil, "empty name clears")

    var tr2 = sample()
    tr2.reassign(paragraph: 2, to: 1)
    check(tr2.paragraphs.map(\.speaker) == [1, 2, 1, 2] && tr2.speakers.map(\.id) == [1, 2], "reassign drops the unused voice")
    tr2.reassign(paragraph: 0, to: nil)
    check(tr2.paragraphs[0].speaker == 3 && tr2.speakers.map(\.id).sorted() == [1, 2, 3], "reassign to a new voice")

    let tr3 = sample()
    check(tr3.paragraphIndex(at: -1) == nil && tr3.paragraphIndex(at: 0) == 0 && tr3.paragraphIndex(at: 1.1) == 0
          && tr3.paragraphIndex(at: 1.2) == 1 && tr3.paragraphIndex(at: 99) == 3, "paragraph at time")
}

// MARK: - Export

do {
    var tr = sample()
    tr.rename(speaker: 1, to: "Paris")
    let date = Date(timeIntervalSince1970: 1_761_220_800)
    let text = Exporter.plainText(title: "Standup", date: date, duration: 4, transcript: tr)
    check(text.hasPrefix("Standup\n") && text.contains("\nParis  0:00\nHello.\n") && text.contains("\nSpeaker 2  0:01\nHi.\n"), "plain text:\n\(text)")

    let srt = Exporter.srt(transcript: tr)
    check(srt.hasPrefix("1\n00:00:00,000 --> 00:00:01,000\nParis: Hello.\n\n2\n00:00:01,200 --> 00:00:02,000\nSpeaker 2: Hi.\n"), "srt:\n\(srt)")
    check(srt.components(separatedBy: "\n\n").filter { !$0.isEmpty }.count == 4, "srt cue count")

    // Long paragraph: cues ≤ 6 s, no overlaps, every word present.
    var words: [Word] = []
    for i in 0..<50 { words.append(w(i % 7 == 6 ? "word." : "word", Double(i) * 0.4, Double(i) * 0.4 + 0.3)) }
    let long = TranscriptBuilder.build(words: words, turns: [])
    let cues = Exporter.srt(transcript: long).components(separatedBy: "\n\n").filter { !$0.isEmpty }
    let spans = cues.map { cue -> (Double, Double) in
        let line = cue.components(separatedBy: "\n")[1]
        func secs(_ s: String) -> Double {
            let p = s.replacingOccurrences(of: ",", with: ":").split(separator: ":").map { Double($0)! }
            return p[0] * 3600 + p[1] * 60 + p[2] + p[3] / 1000
        }
        let parts = line.components(separatedBy: " --> ")
        return (secs(parts[0]), secs(parts[1]))
    }
    check(spans.allSatisfy { $0.1 - $0.0 <= 6.0 + 1e-9 && $0.1 > $0.0 }, "cue length")
    check(zip(spans, spans.dropFirst()).allSatisfy { $0.1 <= $1.0 }, "cues don't overlap")
    let wordCount = cues.map { $0.components(separatedBy: "\n").dropFirst(2).joined(separator: " ").split(separator: " ").count }.reduce(0, +)
    check(wordCount == 50, "every word in the subtitles, got \(wordCount)")
    check(!Exporter.srt(transcript: long).contains("Speaker 1:"), "no speaker prefix with one voice")

    let wrapped = Exporter.wrap("The quick brown fox jumps over the lazy dog and keeps running far")
    let lines = wrapped.components(separatedBy: "\n")
    check(lines.count == 2 && abs(lines[0].count - lines[1].count) < 10, "wrap balances: \(lines)")
    check(Exporter.wrap("short line") == "short line", "short lines unwrapped")
}

// MARK: - Search and format

do {
    let text = "We met at the Café, then the cafe closed. CAFE!"
    check(Search.ranges(of: "cafe", in: text).count == 3, "case and diacritic insensitive")
    check(Search.ranges(of: "  ", in: text).isEmpty, "blank query")
    let runs = Search.runs(of: "a cafe b", matching: "CAFÉ")
    check(runs.map(\.0) == ["a ", "cafe", " b"] && runs.map(\.1) == [false, true, false], "runs")
    let long = String(repeating: "alpha beta ", count: 30) + "needle " + String(repeating: "gamma delta ", count: 30)
    let snip = Search.snippet(of: long, around: Search.ranges(of: "needle", in: long)[0])
    check(snip.hasPrefix("…") && snip.hasSuffix("…") && snip.contains("needle") && snip.count < 150 && !snip.contains("  "), "snippet: \(snip)")

    var r = Recording(id: UUID(), title: "Budget review", created: Date(), duration: 60, audioFile: "a.m4a", status: .ready)
    var words: [Word] = []
    for i in 0..<10 { words.append(w("budget.", Double(i) * 10, Double(i) * 10 + 1)) }
    let tr = TranscriptBuilder.build(words: words, turns: [])
    let hits = Search.hits(query: "budget", recording: r, transcript: tr)
    check(hits.count == 4 && hits[0].paragraphID == nil && hits[1].paragraphID == 0, "title + 3 paragraphs, got \(hits.count)")
    r.title = "Notes"
    check(Search.hits(query: "budget", recording: r, transcript: tr).count == 3, "3 paragraphs without title")

    check(Format.clock(7) == "0:07" && Format.clock(245.9) == "4:05" && Format.clock(3723) == "1:02:03", "clock")
    check(Format.srtTime(62.3456) == "00:01:02,346", "srt time")
    check(Format.length(35) == "35 s" && Format.length(2520) == "42 min" && Format.length(3900) == "1 h 05 min", "length")
    check(Format.fileName("a/b: c?") == "a b  c" && Format.fileName("///") == "Recording", "file names: \(Format.fileName("a/b: c?"))")
}

// MARK: - Live captions

do {
    func p(_ text: String, _ start: Double) -> Piece { Piece(text: text, start: start, end: start + 0.08) }
    // "understand" arrives as two pieces in two different batches.
    let batch1 = [p(" I", 0.0), p(" under", 0.3)]
    let batch2 = [p("stand", 0.4), p(".", 0.5), p(" Yes", 2.0)]
    let words = Pieces.words(from: batch1 + batch2)
    check(words.map(\.text) == ["I", "understand.", "Yes"], "words straddle batches: \(words.map(\.text))")
    // "stand" ends at 0.48; the "." at 0.58 doesn't stretch the word.
    check(words[1].start == 0.3 && abs(words[1].end - 0.48) < 1e-9, "word spans its letters, not its punctuation: \(words[1])")
    let late = Pieces.words(from: [p(" morning", 30.4), p(".", 31.76)])
    check(late.map(\.text) == ["morning."] && abs(late[0].end - 30.48) < 1e-9, "late full stop stays out of the next turn")
    check(Pieces.words(from: []).isEmpty && Pieces.words(from: [p("\u{2581}hi", 0)]).map(\.text) == ["hi"], "edge cases")

    var captions = CaptionText()
    captions.append(batch1)
    captions.append(batch2)
    check(captions.paragraphs == ["I understand.", "Yes"], "a pause starts a new caption paragraph: \(captions.paragraphs)")
    captions.append([p(",", 2.1), p(" go", 2.2)])
    check(captions.paragraphs.last == "Yes, go" && captions.text == "I understand.\n\nYes, go", "joins within a paragraph")
    // A long run without pauses breaks at a sentence end once it passes 25 s.
    var long = CaptionText()
    var t0 = 0.0
    for i in 0..<60 {
        long.append([p(" word", t0), p(i % 5 == 4 ? "." : "", t0 + 0.1)].filter { !$0.text.isEmpty })
        t0 += 0.5
    }
    check(long.paragraphs.count == 2 && long.paragraphs[0].hasSuffix("."), "long run breaks at a sentence: \(long.paragraphs.map(\.count))")
}

// MARK: - Resampling a long stream

do {
    // 60 s of 48 kHz in the tap's 4096-frame buffers. One converter for the
    // stream keeps the total exact; caption timings depend on it.
    let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    let block = sine(format: format, seconds: 4096.0 / 48_000)
    let converter = StreamConverter.speech()
    var total = 0
    let blocks = Int((60.0 * 48_000 / 4096).rounded(.up))
    for _ in 0..<blocks { total += Int(try converter.convert(block).frameLength) }
    let expected = Double(blocks * 4096) / 3
    check(abs(Double(total) - expected) < 64, "no drift over a minute: \(total) vs \(expected)")
    let out = try converter.convert(block)
    check(out.format.sampleRate == 16_000 && out.format.channelCount == 1, "16 kHz mono out")
    // Same format in → a copy, not the caller's buffer.
    let same = StreamConverter(to: format)
    let copy = try same.convert(block)
    check(copy !== block && copy.frameLength == block.frameLength && copy.floatChannelData![0][100] == block.floatChannelData![0][100], "pass-through copies")
}

// MARK: - Library, end to end on disk

@MainActor
final class FakeEngine: Transcribing {
    var isReady = true
    var calls = 0
    var diarizeCalls = 0
    /// Seconds a full pass takes, cancellably — for the preemption check.
    var slow = 0.0
    func transcribe(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> (words: [Word], turns: [SpeakerTurn]) {
        calls += 1
        guard FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileNoSuchFile) }
        progress(0.5)
        if slow > 0 { try await Task.sleep(nanoseconds: UInt64(slow * 1e9)) }
        return ([w("Budget", 0, 0.5), w("first.", 0.6, 1.0), w("Agreed.", 1.5, 2.0)], [t("x", 0, 1.2), t("y", 1.2, 2.5)])
    }
    func diarize(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> [SpeakerTurn] {
        diarizeCalls += 1
        guard FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileNoSuchFile) }
        return [t("a", 0, 1.0), t("b", 1.0, 3.0)]
    }
}

@MainActor
func capture(_ library: Library, _ r: Recording, seconds: Double) throws {
    // The way Recorder does it: PCM CAF, float processing format.
    let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    let file = try AVAudioFile(forWriting: library.audioURL(r), settings: CaptureSettings.pcm(sampleRate: 48_000), commonFormat: .pcmFormatFloat32, interleaved: false)
    try file.write(from: sine(format: format, seconds: seconds))
}

@MainActor
func waitUntil(_ condition: () -> Bool) async {
    for _ in 0..<500 where !condition() { try? await Task.sleep(nanoseconds: 10_000_000) }
}

let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("verbatim-logiccheck-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)

do {
    let library = Library(root: scratch)
    let engine = FakeEngine()
    let r = library.beginRecording()
    check(r.status == .recording && FileManager.default.fileExists(atPath: library.folder(r.id).appendingPathComponent("recording.json").path), "record exists before capture")

    try capture(library, r, seconds: 20)
    // Captions that missed audio hand over no words: the full pass runs.
    library.finishRecording(r.id, duration: 20.0, liveText: "budget first agreed", words: nil)
    library.processPending(using: engine)
    await waitUntil { library.recording(r.id)?.status == .ready && library.recording(r.id)?.audioFile == "audio.m4a" }

    let done = library.recording(r.id)!
    check(done.status == .ready && done.speakerCount == 2 && done.preview == "Budget first.", "processed: \(done)")
    check(done.audioFile == "audio.m4a" && !FileManager.default.fileExists(atPath: library.folder(r.id).appendingPathComponent("capture.caf").path), "capture compressed and removed")
    let m4a = AudioFiles.duration(of: library.audioURL(done))
    check(abs(m4a - 20.0) < 0.05, "compressed audio keeps its length: \(m4a)")
    // 16-bit 48 kHz PCM is 768 kbit/s; 64 kbit/s AAC plus the m4a's ~58 KB of
    // fixed overhead comes to under a sixth of that at 20 s, a twelfth at an hour.
    let pcmSize = 20.0 * 48_000 * 2
    let aacSize = Double((try? FileManager.default.attributesOfItem(atPath: library.audioURL(done).path)[.size] as? Int) ?? 0)
    check(aacSize > 0 && aacSize < pcmSize / 6, "AAC is much smaller: \(aacSize) vs \(pcmSize)")
    check(engine.calls == 1 && engine.diarizeCalls == 0, "transcribed once")

    library.editTranscript(r.id) { $0.rename(speaker: 1, to: "Paris") }
    library.rename(r.id, to: "  Budget  ")

    // A second library over the same folder sees everything that was saved.
    let reopened = Library(root: scratch)
    check(reopened.recordings.count == 1 && reopened.recordings[0].title == "Budget", "persisted")
    reopened.loadTranscript(r.id)
    check(reopened.transcripts[r.id]?.speaker(1).name == "Paris", "transcript edits persisted")

    await reopened.prepareSearch()
    let hits = reopened.search("agreed")
    check(hits.count == 1 && hits[0].paragraphID == 1, "search finds the paragraph: \(hits)")

    // Not ready → nothing runs.
    let r2 = reopened.beginRecording()
    reopened.finishRecording(r2.id, duration: 1, liveText: nil, words: nil)
    let idle = FakeEngine()
    idle.isReady = false
    reopened.processPending(using: idle)
    try? await Task.sleep(nanoseconds: 50_000_000)
    check(idle.calls == 0 && reopened.recording(r2.id)?.status == .queued, "waits for the models")
    // A queued recording whose audio never got written fails cleanly.
    reopened.processPending(using: engine)
    await waitUntil { if case .failed = reopened.recording(r2.id)?.status { return true } else { return false } }
    if case .failed = reopened.recording(r2.id)?.status {} else { check(false, "missing audio fails: \(String(describing: reopened.recording(r2.id)?.status))") }
    reopened.delete(r2.id)
    check(!FileManager.default.fileExists(atPath: reopened.folder(r2.id).path) && reopened.recording(r2.id) == nil, "delete")

    // Captions that heard everything: their words are kept, only speakers are added.
    let live = FakeEngine()
    let r3 = reopened.beginRecording()
    try capture(reopened, r3, seconds: 3)
    let heard = [w("Hello", 0.2, 0.6), w("there.", 0.7, 0.9), w("Hi.", 1.4, 1.7)]
    reopened.finishRecording(r3.id, duration: 3, liveText: "Hello there.\n\nHi.", words: heard)
    check(FileManager.default.fileExists(atPath: reopened.folder(r3.id).appendingPathComponent("words.json").path), "caption words saved")
    reopened.processPending(using: live)
    await waitUntil { reopened.recording(r3.id)?.status == .ready }
    let tr3 = reopened.transcripts[r3.id]
    check(live.calls == 0 && live.diarizeCalls == 1, "speakers only: \(live.calls) full, \(live.diarizeCalls) diarize")
    check(tr3?.paragraphs.map(\.text) == ["Hello there.", "Hi."] && tr3?.speakers.count == 2, "caption words become the transcript: \(String(describing: tr3?.paragraphs.map(\.text)))")
    check(!FileManager.default.fileExists(atPath: reopened.folder(r3.id).appendingPathComponent("words.json").path), "words file tidied away")

    // A recording takes the recogniser from a file job: the job goes back in
    // the queue, nothing starts while capturing, and the queue resumes after.
    let slow = FakeEngine()
    slow.slow = 1.0
    let r4 = reopened.beginRecording()
    try capture(reopened, r4, seconds: 2)
    reopened.finishRecording(r4.id, duration: 2, liveText: nil, words: nil)
    reopened.processPending(using: slow)
    await waitUntil { reopened.recording(r4.id)?.status == .processing }
    let r5 = reopened.beginRecording()
    await waitUntil { reopened.recording(r4.id)?.status == .queued }
    check(reopened.recording(r4.id)?.status == .queued && reopened.capturing == r5.id, "file job preempted by recording")
    reopened.processPending(using: slow)
    try? await Task.sleep(nanoseconds: 100_000_000)
    check(reopened.recording(r4.id)?.status == .queued, "queue waits while capturing")
    try capture(reopened, r5, seconds: 2)
    slow.slow = 0
    reopened.finishRecording(r5.id, duration: 2, liveText: nil, words: nil)
    reopened.processPending(using: slow)
    await waitUntil { reopened.recording(r4.id)?.status == .ready && reopened.recording(r5.id)?.status == .ready }
    check(reopened.recording(r4.id)?.status == .ready && reopened.recording(r5.id)?.status == .ready && reopened.capturing == nil, "queue resumes after recording")
    await waitUntil { !reopened.isWorking }
    check(!reopened.isWorking, "queue idles when done")
}

// MARK: - Crash mid-recording

do {
    let library = Library(root: scratch)
    let r = library.beginRecording()
    let child = Process()
    child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    child.arguments = ["--write-and-die", library.audioURL(r).path]
    try child.run()
    child.waitUntilExit()
    check(child.terminationReason == .uncaughtSignal, "child was killed")
    let seconds = AudioFiles.duration(of: library.audioURL(r))
    print("  CAF after SIGKILL reads as \(String(format: "%.3f", seconds)) s of 3.000 s written")
    check(seconds > 2.0, "killed capture is still readable")

    let recovered = Library(root: scratch)
    let rr = recovered.recording(r.id)
    check(rr?.status == .queued && (rr?.duration ?? 0) > 2.0, "recovered and queued: \(String(describing: rr))")

    let empty = recovered.beginRecording()  // nothing ever written
    let again = Library(root: scratch)
    if case .failed = again.recording(empty.id)?.status {} else { check(false, "empty interrupted capture fails") }
}

try? FileManager.default.removeItem(at: scratch)
print(failures == 0 ? "logiccheck: all \(checks) checks passed" : "logiccheck: \(failures) of \(checks) checks FAILED")
exit(failures == 0 ? 0 : 1)
