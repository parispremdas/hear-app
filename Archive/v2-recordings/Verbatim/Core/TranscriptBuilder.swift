import Foundation

/// Turns the recogniser's words and the diarizer's speaker turns into
/// speaker-labelled paragraphs.
enum TranscriptBuilder {
    /// A paragraph ends at a sentence end followed by at least this much silence…
    static let pauseBreak = 2.0
    /// …or at the first sentence end once it has run this long, so a monologue
    /// still gets timestamps you can navigate by.
    static let softLength = 40.0
    /// Silence this long ends a paragraph even mid-sentence.
    static let silenceBreak = 5.0
    /// Hard cap for audio the recogniser didn't punctuate.
    static let hardLength = 120.0
    /// A lone word is moved to the voice around it when less than this share
    /// of it overlaps the turn it was given — the turn edge clipped it.
    static let weakOverlap = 0.5

    static func build(words: [Word], turns: [SpeakerTurn]) -> Transcript {
        let speakers = assignSpeakers(words: words, turns: turns)
        let paragraphs = paragraphs(words: words, speakers: speakers)
        let ids = Set(paragraphs.map(\.speaker)).sorted()
        return Transcript(paragraphs: paragraphs, speakers: ids.map { Speaker(id: $0) })
    }

    /// One speaker number per word, 1-based, numbered in order of first speech
    /// so "Speaker 1" is whoever talks first.
    static func assignSpeakers(words: [Word], turns rawTurns: [SpeakerTurn]) -> [Int] {
        guard !words.isEmpty else { return [] }
        let turns = rawTurns.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        guard !turns.isEmpty else { return Array(repeating: 1, count: words.count) }

        // Turns can overlap (two people at once), so their ends aren't sorted.
        // A running max of the ends lets the scan skip every turn that finished
        // before the current word.
        var maxEnd: [Double] = []
        maxEnd.reserveCapacity(turns.count)
        for turn in turns { maxEnd.append(max(maxEnd.last ?? -.infinity, turn.end)) }

        var labels: [String?] = Array(repeating: nil, count: words.count)
        var strength: [Double] = Array(repeating: 0, count: words.count)
        var lo = 0
        for (i, word) in words.enumerated() {
            while lo < turns.count, maxEnd[lo] <= word.start { lo += 1 }
            let duration = word.end - word.start
            var best: (label: String, overlap: Double)?
            var j = lo
            while j < turns.count, turns[j].start <= word.end {
                let turn = turns[j]
                let overlap: Double
                if duration < 0.01 {
                    // Zero-length token: count it as inside the turn that holds it.
                    overlap = (turn.start <= word.start && word.start < turn.end) ? 1 : 0
                } else {
                    overlap = max(0, min(word.end, turn.end) - max(word.start, turn.start)) / duration
                }
                if overlap > 0, overlap > (best?.overlap ?? 0) { best = (turn.speaker, overlap) }
                j += 1
            }
            labels[i] = best?.label
            strength[i] = best?.overlap ?? 0
        }

        // Words in the diarizer's gaps take the voice of the nearer neighbour in time.
        fillGaps(&labels, words: words)
        guard labels.contains(where: { $0 != nil }) else { return Array(repeating: 1, count: words.count) }
        var resolved = labels.map { $0! }

        // A single word flipped to another voice between two words of the same
        // voice, and only barely inside its turn, is the turn edge clipping it.
        if resolved.count >= 3 {
            for i in 1..<(resolved.count - 1)
            where resolved[i] != resolved[i - 1]
                && resolved[i - 1] == resolved[i + 1]
                && strength[i] < weakOverlap
            {
                resolved[i] = resolved[i - 1]
            }
        }

        var numbers: [String: Int] = [:]
        return resolved.map { label in
            if let n = numbers[label] { return n }
            let n = numbers.count + 1
            numbers[label] = n
            return n
        }
    }

    private static func fillGaps(_ labels: inout [String?], words: [Word]) {
        let n = labels.count
        var prev: [Int?] = Array(repeating: nil, count: n)
        var next: [Int?] = Array(repeating: nil, count: n)
        var last: Int?
        for i in 0..<n {
            if labels[i] != nil { last = i }
            prev[i] = last
        }
        last = nil
        for i in stride(from: n - 1, through: 0, by: -1) {
            if labels[i] != nil { last = i }
            next[i] = last
        }
        for i in 0..<n where labels[i] == nil {
            switch (prev[i], next[i]) {
            case let (p?, q?):
                let before = words[i].start - words[p].end
                let after = words[q].start - words[i].end
                labels[i] = before <= after ? labels[p] : labels[q]
            case let (p?, nil): labels[i] = labels[p]
            case let (nil, q?): labels[i] = labels[q]
            case (nil, nil): break
            }
        }
    }

    static func paragraphs(words: [Word], speakers: [Int]) -> [Paragraph] {
        precondition(words.count == speakers.count)
        var result: [Paragraph] = []
        var current: [Word] = []
        var currentSpeaker = 0

        func flush() {
            guard !current.isEmpty else { return }
            result.append(Paragraph(id: result.count, speaker: currentSpeaker, words: current))
            current = []
        }

        for (word, speaker) in zip(words, speakers) {
            if let prev = current.last, let first = current.first {
                let gap = word.start - prev.end
                let length = prev.end - first.start
                let sentenceEnd = endsSentence(prev.text)
                if speaker != currentSpeaker
                    || (sentenceEnd && gap >= pauseBreak)
                    || (sentenceEnd && length >= softLength)
                    || gap >= silenceBreak
                    || length >= hardLength
                {
                    flush()
                }
            }
            if current.isEmpty { currentSpeaker = speaker }
            current.append(word)
        }
        flush()
        return result
    }

    static func endsSentence(_ text: String) -> Bool {
        var trimmed = Substring(text)
        // "end.\"" and "end.)" still end the sentence.
        while let last = trimmed.last, "\"')]’”".contains(last) { trimmed = trimmed.dropLast() }
        guard let last = trimmed.last else { return false }
        return ".?!…。？！".contains(last)
    }
}
