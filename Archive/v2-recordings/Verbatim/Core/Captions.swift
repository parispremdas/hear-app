import Foundation

/// One recogniser token as it streams out, in seconds from the start of the
/// recording. A piece that starts a word begins with a space.
struct Piece: Hashable, Sendable {
    var text: String
    var start: Double
    var end: Double
}

enum Pieces {
    /// Joins sub-word pieces into words. The recogniser hands pieces over in
    /// batches and a word can straddle two of them, so this runs over the
    /// whole stream rather than batch by batch.
    static func words(from pieces: [Piece]) -> [Word] {
        var words: [Word] = []
        var current: Word?
        for piece in pieces {
            let startsWord = piece.text.hasPrefix(" ") || piece.text.hasPrefix("\u{2581}")
            let text = piece.text.trimmingCharacters(in: CharacterSet(charactersIn: " \u{2581}"))
            if startsWord || current == nil {
                if let word = current, !word.text.isEmpty { words.append(word) }
                current = Word(text: text, start: piece.start, end: piece.end)
            } else if var word = current {
                word.text += text
                // Closing punctuation is emitted once the pause after the word
                // is heard — up to a second later. It mustn't stretch the word
                // into whoever speaks next.
                if text.contains(where: { $0.isLetter || $0.isNumber }) {
                    word.end = max(word.end, piece.end)
                }
                current = word
            }
        }
        if let word = current, !word.text.isEmpty { words.append(word) }
        return words
    }
}

/// Live captions, broken into paragraphs at pauses so the reader can see
/// where one thought ends and the next begins.
struct CaptionText: Sendable {
    private(set) var paragraphs: [String] = []
    private var lastStart: Double?
    private var paragraphStart = 0.0

    /// A silence this long between words starts a new paragraph.
    static let pause = 1.2
    /// A paragraph that has run this long breaks at its next sentence end.
    static let longParagraph = 25.0

    var text: String { paragraphs.joined(separator: "\n\n") }

    mutating func append(_ pieces: [Piece]) {
        for piece in pieces {
            let startsWord = piece.text.hasPrefix(" ")
            if startsWord, let lastStart, let last = paragraphs.last {
                let pause = piece.start - lastStart >= Self.pause
                let long = piece.start - paragraphStart >= Self.longParagraph
                    && TranscriptBuilder.endsSentence(last)
                if pause || long {
                    paragraphs.append("")
                    paragraphStart = piece.start
                }
            }
            if paragraphs.isEmpty {
                paragraphs.append("")
                paragraphStart = piece.start
            }
            let i = paragraphs.count - 1
            paragraphs[i] += paragraphs[i].isEmpty
                ? piece.text.trimmingCharacters(in: .whitespaces) : piece.text
            lastStart = piece.start
        }
    }
}
