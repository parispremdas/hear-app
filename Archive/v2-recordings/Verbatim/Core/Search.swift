import Foundation

struct SearchHit: Hashable, Identifiable, Sendable {
    var recordingID: UUID
    /// nil when the hit is in the title or the live text.
    var paragraphID: Int?
    var snippet: String
    var time: Double?

    var id: String { "\(recordingID)-\(paragraphID ?? -1)" }
}

enum Search {
    static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    static func ranges(of query: String, in text: String) -> [Range<String.Index>] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        var found: [Range<String.Index>] = []
        var from = text.startIndex
        while from < text.endIndex, let r = text.range(of: needle, options: options, range: from..<text.endIndex) {
            found.append(r)
            from = r.upperBound
        }
        return found
    }

    /// The text split into runs, `true` where the run matches the query —
    /// the UI sets those in bold.
    static func runs(of text: String, matching query: String) -> [(String, Bool)] {
        let hits = ranges(of: query, in: text)
        guard !hits.isEmpty else { return [(text, false)] }
        var runs: [(String, Bool)] = []
        var cursor = text.startIndex
        for hit in hits {
            if cursor < hit.lowerBound { runs.append((String(text[cursor..<hit.lowerBound]), false)) }
            runs.append((String(text[hit]), true))
            cursor = hit.upperBound
        }
        if cursor < text.endIndex { runs.append((String(text[cursor...]), false)) }
        return runs
    }

    /// A window of text around the first match, cut at word boundaries.
    static func snippet(of text: String, around range: Range<String.Index>, radius: Int = 60) -> String {
        var start = text.index(range.lowerBound, offsetBy: -radius, limitedBy: text.startIndex) ?? text.startIndex
        var end = text.index(range.upperBound, offsetBy: radius, limitedBy: text.endIndex) ?? text.endIndex
        if start > text.startIndex, let space = text[start..<range.lowerBound].firstIndex(of: " ") {
            start = text.index(after: space)
        }
        if end < text.endIndex, let space = text[range.upperBound..<end].lastIndex(of: " ") {
            end = space
        }
        let body = text[start..<end].trimmingCharacters(in: .whitespaces)
        return (start > text.startIndex ? "…" : "") + body + (end < text.endIndex ? "…" : "")
    }

    /// Hits for one recording: its title, then up to `limit` paragraphs.
    static func hits(
        query: String, recording: Recording, transcript: Transcript?, limit: Int = 3
    ) -> [SearchHit] {
        var hits: [SearchHit] = []
        if let r = ranges(of: query, in: recording.title).first {
            hits.append(SearchHit(
                recordingID: recording.id, paragraphID: nil,
                snippet: snippet(of: recording.title, around: r), time: nil))
        }
        if let transcript {
            var found = 0
            for p in transcript.paragraphs where found < limit {
                let text = p.text
                guard let r = ranges(of: query, in: text).first else { continue }
                hits.append(SearchHit(
                    recordingID: recording.id, paragraphID: p.id,
                    snippet: snippet(of: text, around: r), time: p.start))
                found += 1
            }
        } else if let live = recording.liveText, let r = ranges(of: query, in: live).first,
                  hits.isEmpty
        {
            hits.append(SearchHit(
                recordingID: recording.id, paragraphID: nil, snippet: snippet(of: live, around: r), time: nil))
        }
        return hits
    }
}
