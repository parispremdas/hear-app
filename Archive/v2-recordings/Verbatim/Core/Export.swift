import Foundation

enum Exporter {
    /// Speaker-labelled plain text, the format people paste into notes and email.
    static func plainText(title: String, date: Date, duration: Double, transcript: Transcript) -> String {
        var out = "\(title)\n"
        out += "\(date.formatted(date: .long, time: .shortened)) · \(Format.length(duration))\n"
        var lastSpeaker: Int?
        for p in transcript.paragraphs {
            out += "\n"
            if p.speaker != lastSpeaker {
                out += "\(transcript.speaker(p.speaker).displayName)  \(Format.clock(p.start))\n"
            } else {
                out += "\(Format.clock(p.start))\n"
            }
            out += p.text + "\n"
            lastSpeaker = p.speaker
        }
        return out
    }

    /// Subtitle cues are short enough to read in one glance.
    static let cueMaxSeconds = 6.0
    static let cueMaxCharacters = 84
    static let lineCharacters = 42

    /// SubRip subtitles, one cue per few seconds, the speaker's name opening
    /// each cue where the voice changes.
    static func srt(transcript: Transcript) -> String {
        struct Cue { var start: Double; var end: Double; var text: String }
        var cues: [Cue] = []
        var lastSpeaker: Int?

        for p in transcript.paragraphs {
            var words: [Word] = []
            var prefix = p.speaker != lastSpeaker && transcript.speakers.count > 1
                ? "\(transcript.speaker(p.speaker).displayName): " : ""
            lastSpeaker = p.speaker

            func emit() {
                guard let first = words.first, let last = words.last else { return }
                let text = prefix + words.map(\.text).joined(separator: " ")
                cues.append(Cue(start: first.start, end: max(last.end, first.start + 0.3), text: text))
                prefix = ""
                words = []
            }

            for word in p.words {
                if let first = words.first {
                    let chars = prefix.count + words.reduce(0) { $0 + $1.text.count + 1 } + word.text.count
                    if word.end - first.start > cueMaxSeconds || chars > cueMaxCharacters {
                        emit()
                    }
                }
                words.append(word)
                if TranscriptBuilder.endsSentence(word.text),
                   prefix.count + words.reduce(0, { $0 + $1.text.count + 1 }) >= lineCharacters
                {
                    emit()
                }
            }
            emit()
        }

        var out = ""
        for (n, cue) in cues.enumerated() {
            // A cue must not run into the next one.
            let end = n + 1 < cues.count ? min(cue.end, cues[n + 1].start) : cue.end
            out += "\(n + 1)\n\(Format.srtTime(cue.start)) --> \(Format.srtTime(max(end, cue.start + 0.1)))\n"
            out += wrap(cue.text) + "\n\n"
        }
        return out
    }

    /// Two balanced lines rather than one long one.
    static func wrap(_ text: String) -> String {
        guard text.count > lineCharacters else { return text }
        let words = text.split(separator: " ")
        let target = text.count / 2
        var best = 1
        var bestDistance = Int.max
        var running = 0
        for i in 0..<(words.count - 1) {
            running += words[i].count + (i > 0 ? 1 : 0)
            let distance = abs(running - target)
            if distance < bestDistance {
                bestDistance = distance
                best = i + 1
            }
        }
        return words[..<best].joined(separator: " ") + "\n" + words[best...].joined(separator: " ")
    }
}
