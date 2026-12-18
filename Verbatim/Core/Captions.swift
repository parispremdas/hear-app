import Foundation

// Plain Swift, no UIKit or FluidAudio, so it builds and runs on macOS
// (Tools/logiccheck).

/// One recogniser token as it streams out, in seconds from the start of the
/// current stretch of listening. A piece that starts a word begins with a space.
struct Piece: Hashable, Sendable {
    var text: String
    var start: Double
}

/// The conversation so far. It lives only in memory: Stop throws it away.
/// Broken into paragraphs at pauses so the reader can see where one thought
/// ends and the next begins.
struct CaptionText: Equatable, Sendable {
    private(set) var paragraphs: [String] = []
    private var lastStart: Double?
    private var paragraphStart = 0.0
    private var breakPending = false

    /// A silence this long between words starts a new paragraph.
    static let pause = 1.2
    /// A paragraph that has run this long breaks at its next sentence end.
    static let longParagraph = 25.0

    var text: String { paragraphs.joined(separator: "\n\n") }
    var isEmpty: Bool { paragraphs.isEmpty }

    /// After the user pauses, the next words start a new paragraph. Piece
    /// times restart from zero with each stretch of listening, so the gap
    /// can't be measured — it has to be marked.
    mutating func breakParagraph() {
        breakPending = true
        lastStart = nil
    }

    mutating func append(_ pieces: [Piece]) {
        for piece in pieces {
            let startsWord = piece.text.hasPrefix(" ")
            if startsWord, let last = paragraphs.last, !last.isEmpty {
                let paused = lastStart.map { piece.start - $0 >= Self.pause } ?? false
                let long = piece.start - paragraphStart >= Self.longParagraph && Self.endsSentence(last)
                if breakPending || paused || long {
                    paragraphs.append("")
                    paragraphStart = piece.start
                }
            }
            if paragraphs.isEmpty {
                paragraphs.append("")
                paragraphStart = piece.start
            }
            breakPending = false
            let i = paragraphs.count - 1
            paragraphs[i] += paragraphs[i].isEmpty
                ? piece.text.trimmingCharacters(in: .whitespaces) : piece.text
            lastStart = piece.start
        }
    }

    static func endsSentence(_ text: String) -> Bool {
        var trimmed = Substring(text)
        // "end.\"" and "end.)" still end the sentence.
        while let last = trimmed.last, "\"')]’”".contains(last) { trimmed = trimmed.dropLast() }
        guard let last = trimmed.last else { return false }
        return ".?!…".contains(last)
    }
}

/// Whether the phone is being held upside down, from gravity along the
/// phone's long axis: about −1 upright, +1 upside down, near 0 lying flat or
/// on its side. The gap between the two thresholds stops it flickering when
/// the phone is tilted back to be read; flat or sideways, it keeps its last answer.
struct FlipState: Equatable, Sendable {
    private(set) var isFlipped = false

    static let threshold = 0.4

    mutating func update(gravityY y: Double) {
        if !isFlipped, y > Self.threshold {
            isFlipped = true
        } else if isFlipped, y < -Self.threshold {
            isFlipped = false
        }
    }
}
