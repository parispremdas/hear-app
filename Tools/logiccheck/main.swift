// Builds the app's platform-independent code on macOS and checks it.
// Run: Tools/logiccheck/run.sh
import AVFoundation
import Foundation

var failures = 0
var checks = 0

func check(_ condition: @autoclosure () -> Bool, _ message: String, line: Int = #line) {
    checks += 1
    if !condition() {
        failures += 1
        print("FAIL line \(line): \(message)")
    }
}

func p(_ text: String, _ start: Double) -> Piece { Piece(text: text, start: start) }

// MARK: - Captions

do {
    var captions = CaptionText()
    check(captions.isEmpty && captions.text.isEmpty, "starts empty")
    captions.append([p(" I", 0.0), p(" under", 0.3)])
    captions.append([p("stand", 0.4), p(".", 0.5), p(" Yes", 2.0)])
    check(captions.paragraphs == ["I understand.", "Yes"], "a pause starts a new paragraph: \(captions.paragraphs)")
    captions.append([p(",", 2.1), p(" go", 2.2)])
    check(captions.paragraphs.last == "Yes, go" && captions.text == "I understand.\n\nYes, go", "joins within a paragraph")

    // After the user pauses, times restart from zero: the break must be marked.
    captions.breakParagraph()
    captions.append([p(" Back", 0.0), p(" again", 0.3)])
    check(captions.paragraphs == ["I understand.", "Yes, go", "Back again"], "resume starts a paragraph: \(captions.paragraphs)")
    captions.append([p(" more", 0.6)])
    check(captions.paragraphs.count == 3, "only one break per resume")

    // A sub-word piece never starts a paragraph, even after a long gap.
    var split = CaptionText()
    split.append([p(" under", 0.0), p("stand", 5.0)])
    check(split.paragraphs == ["understand"], "no break inside a word: \(split.paragraphs)")

    // A long run without pauses breaks at a sentence end once it passes 25 s.
    var long = CaptionText()
    var t = 0.0
    for i in 0..<60 {
        long.append([p(" word", t)] + (i % 5 == 4 ? [p(".", t + 0.1)] : []))
        t += 0.5
    }
    check(long.paragraphs.count == 2 && long.paragraphs[0].hasSuffix("."), "long run breaks at a sentence: \(long.paragraphs.map(\.count))")

    check(CaptionText.endsSentence("done.\"") && CaptionText.endsSentence("really?")
          && !CaptionText.endsSentence("e.g") && !CaptionText.endsSentence(""), "sentence ends")
}

// MARK: - Upside down

do {
    var flip = FlipState()
    check(!flip.isFlipped, "starts upright")
    flip.update(gravityY: -0.9)
    check(!flip.isFlipped, "upright stays upright")
    flip.update(gravityY: 0.3)
    check(!flip.isFlipped, "tilted, not yet upside down")
    flip.update(gravityY: 0.8)
    check(flip.isFlipped, "upside down flips")
    // Laid flat or on its side, or tilted back to read: keep the last answer.
    for y in [0.0, 0.2, -0.3, 0.35] { flip.update(gravityY: y) }
    check(flip.isFlipped, "holds through flat and tilted")
    flip.update(gravityY: -0.6)
    check(!flip.isFlipped, "back upright unflips")
}

// MARK: - Resampling a long stream

func sine(format: AVAudioFormat, frames: AVAudioFrameCount) -> AVAudioPCMBuffer {
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
    buffer.frameLength = frames
    let data = buffer.floatChannelData![0]
    for i in 0..<Int(frames) { data[i] = 0.3 * sinf(Float(i) * 2 * .pi * 220 / Float(format.sampleRate)) }
    return buffer
}

do {
    // A minute of 48 kHz in the tap's 4096-frame buffers. One converter for
    // the stream keeps the total exact.
    let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    let block = sine(format: format, frames: 4096)
    let converter = StreamConverter.speech()
    var total = 0
    let blocks = Int((60.0 * 48_000 / 4096).rounded(.up))
    for _ in 0..<blocks { total += Int(try converter.convert(block).frameLength) }
    let expected = Double(blocks * 4096) / 3
    check(abs(Double(total) - expected) < 64, "no drift over a minute: \(total) vs \(expected)")
    let out = try converter.convert(block)
    check(out.format.sampleRate == 16_000 && out.format.channelCount == 1 && out.format.commonFormat == .pcmFormatFloat32
          && !out.format.isInterleaved, "16 kHz mono float, non-interleaved — the recogniser's own format")
    // Stereo in (some routes) → mono out.
    let stereo = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
    // A new converter primes on its first buffer (~7.5 ms) and each call's
    // output varies; across buffers the count is exact bar that priming.
    let stereoBlock = sine(format: stereo, frames: 4410)
    var after = 0
    var channels: AVAudioChannelCount = 0
    for _ in 0..<10 {
        let out = try converter.convert(stereoBlock)
        after += Int(out.frameLength)
        channels = out.format.channelCount
    }
    check(channels == 1 && abs(after - 16_000) < 160, "route change to 44.1 kHz stereo: \(after) of 16000 samples")
    // Same format in → a copy, not the caller's buffer (the tap reuses it).
    let same = StreamConverter(to: format)
    let copy = try same.convert(block)
    check(copy !== block && copy.frameLength == block.frameLength && copy.floatChannelData![0][100] == block.floatChannelData![0][100], "pass-through copies")
}

print(failures == 0 ? "logiccheck: all \(checks) checks passed" : "logiccheck: \(failures) of \(checks) checks FAILED")
exit(failures == 0 ? 0 : 1)
