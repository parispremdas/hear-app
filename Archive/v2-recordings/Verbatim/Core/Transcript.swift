import Foundation

// Plain data, no UIKit and no FluidAudio, so this folder type-checks and runs on
// macOS (see Tools/logiccheck).

/// One recognised word and where it sits in the recording, in seconds.
/// Punctuation stays attached to the word it follows ("meeting.").
struct Word: Codable, Hashable, Sendable {
    var text: String
    var start: Double
    var end: Double
}

/// A stretch of audio the diarizer gives to one voice. `speaker` is the
/// diarizer's own label; it is renumbered before anything reaches the UI.
struct SpeakerTurn: Hashable, Sendable {
    var speaker: String
    var start: Double
    var end: Double
}

struct Speaker: Codable, Hashable, Identifiable, Sendable {
    var id: Int
    var name: String?

    var displayName: String { name ?? "Speaker \(id)" }
}

struct Paragraph: Codable, Hashable, Identifiable, Sendable {
    var id: Int
    var speaker: Int
    var words: [Word]

    var start: Double { words.first?.start ?? 0 }
    var end: Double { words.last?.end ?? 0 }
    var text: String { words.map(\.text).joined(separator: " ") }
}

struct Transcript: Codable, Hashable, Sendable {
    var paragraphs: [Paragraph]
    var speakers: [Speaker]

    func speaker(_ id: Int) -> Speaker {
        speakers.first { $0.id == id } ?? Speaker(id: id)
    }

    /// The paragraph playing at `time`: the last one that has started.
    /// Gaps between paragraphs belong to the paragraph before them.
    func paragraphIndex(at time: Double) -> Int? {
        guard let first = paragraphs.first, time >= first.start else { return nil }
        var lo = 0
        var hi = paragraphs.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if paragraphs[mid].start <= time { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// Renaming a voice to a name another voice already has means they are the
    /// same person, so the two are merged rather than left as twins.
    mutating func rename(speaker id: Int, to rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty,
           let twin = speakers.first(where: {
               $0.id != id && $0.name?.compare(name, options: .caseInsensitive) == .orderedSame
           })
        {
            merge(speaker: id, into: twin.id)
            return
        }
        guard let index = speakers.firstIndex(where: { $0.id == id }) else { return }
        speakers[index].name = name.isEmpty ? nil : name
    }

    mutating func merge(speaker id: Int, into target: Int) {
        guard id != target else { return }
        var flat = flattened()
        for i in flat.indices where flat[i].speaker == id { flat[i].speaker = target }
        speakers.removeAll { $0.id == id }
        reflow(flat)
    }

    /// Fix one paragraph the diarizer got wrong. `nil` makes a new voice.
    mutating func reassign(paragraph pid: Int, to target: Int?) {
        let to = target ?? ((speakers.map(\.id).max() ?? 0) + 1)
        if !speakers.contains(where: { $0.id == to }) { speakers.append(Speaker(id: to)) }
        var flat = flattened()
        for i in flat.indices where flat[i].paragraph == pid { flat[i].speaker = to }
        reflow(flat)
        let used = Set(paragraphs.map(\.speaker))
        speakers.removeAll { !used.contains($0.id) }
    }

    private struct FlatWord {
        var word: Word
        var speaker: Int
        var paragraph: Int
    }

    private func flattened() -> [FlatWord] {
        paragraphs.flatMap { p in p.words.map { FlatWord(word: $0, speaker: p.speaker, paragraph: p.id) } }
    }

    /// Re-run the paragraph rules so neighbours that now share a voice join up.
    private mutating func reflow(_ flat: [FlatWord]) {
        paragraphs = TranscriptBuilder.paragraphs(words: flat.map(\.word), speakers: flat.map(\.speaker))
    }
}

enum RecordingStatus: Codable, Hashable, Sendable {
    /// Being captured — or the app died while it was, which `Library` recovers.
    case recording
    case queued
    case processing
    case ready
    case failed(String)
}

struct Recording: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    var title: String
    var created: Date
    var duration: Double
    /// File name inside the recording's folder.
    var audioFile: String
    var status: RecordingStatus
    /// What the live transcriber heard. Shown until the full pass lands.
    var liveText: String?
    var speakerCount: Int?
    /// Opening words, for the library list.
    var preview: String?
}
