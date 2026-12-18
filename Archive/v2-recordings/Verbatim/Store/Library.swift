import Foundation
import Observation

/// What the library needs from the speech engine. A protocol so the library
/// can be exercised on a Mac with a fake (Tools/logiccheck).
@MainActor
protocol Transcribing: AnyObject {
    var isReady: Bool { get }
    /// Words and speakers from the file alone (imports, or captions that missed audio).
    func transcribe(
        _ url: URL, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> (words: [Word], turns: [SpeakerTurn])
    /// Speakers only, for a recording whose live captions already hold every word.
    func diarize(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> [SpeakerTurn]
}

/// Every recording lives in its own folder under Documents/Recordings:
/// `recording.json`, `transcript.json` and the audio. Documents is visible in
/// the Files app, so the recordings are the user's files, not a database.
@MainActor
@Observable
final class Library {
    private(set) var recordings: [Recording] = []
    /// Loaded on demand; the transcript screen and search read from here.
    private(set) var transcripts: [UUID: Transcript] = [:]
    /// 0…1 for the recording being transcribed.
    private(set) var progress: [UUID: Double] = [:]
    private(set) var searchReady = false
    /// True while the transcription queue is running.
    private(set) var isWorking = false
    /// Set by the app from the scene phase. In the background the queue
    /// finishes the job in hand (iOS grants a short grace period) but starts
    /// no new ones, and a job that fails there is retried in the foreground
    /// rather than marked failed — the likeliest cause is being suspended.
    @ObservationIgnored var appIsActive = true

    @ObservationIgnored let root: URL
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var runs = 0
    /// The recording being captured. Nothing else may use the recogniser
    /// meanwhile: the live captions have it.
    @ObservationIgnored private(set) var capturing: UUID?
    @ObservationIgnored private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    @ObservationIgnored private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    nonisolated static var defaultRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Recordings", isDirectory: true)
    }

    init(root: URL = Library.defaultRoot) {
        self.root = root
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        load()
    }

    // MARK: Reading

    func recording(_ id: UUID) -> Recording? {
        recordings.first { $0.id == id }
    }

    func folder(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func audioURL(_ recording: Recording) -> URL {
        folder(recording.id).appendingPathComponent(recording.audioFile)
    }

    private func load() {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        recordings = folders.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("recording.json")) else {
                return nil
            }
            return try? decoder.decode(Recording.self, from: data)
        }
        .sorted { $0.created > $1.created }
        recoverInterrupted()
    }

    /// A recording still marked `.recording` at launch is one the app died
    /// during. The capture file is CAF with an open-ended data chunk, so
    /// everything written before the crash is still readable — keep it and
    /// transcribe it. Work cut short mid-transcription simply goes back in the queue.
    private func recoverInterrupted() {
        for r in recordings {
            switch r.status {
            case .recording:
                let seconds = AudioFiles.duration(of: audioURL(r))
                update(r.id) {
                    if seconds > 0.5 {
                        $0.duration = seconds
                        $0.status = .queued
                    } else {
                        $0.status = .failed("The recording was interrupted before any audio was saved.")
                    }
                }
            case .processing:
                update(r.id) { $0.status = .queued }
            default:
                break
            }
        }
    }

    func loadTranscript(_ id: UUID) {
        guard transcripts[id] == nil else { return }
        let url = folder(id).appendingPathComponent("transcript.json")
        guard let data = try? Data(contentsOf: url),
              let transcript = try? decoder.decode(Transcript.self, from: data)
        else { return }
        transcripts[id] = transcript
    }

    // MARK: Writing

    private func save(_ recording: Recording) {
        let url = folder(recording.id).appendingPathComponent("recording.json")
        try? encoder.encode(recording).write(to: url, options: .atomic)
    }

    private func save(_ transcript: Transcript, for id: UUID) throws {
        let url = folder(id).appendingPathComponent("transcript.json")
        try encoder.encode(transcript).write(to: url, options: .atomic)
    }

    func update(_ id: UUID, _ change: (inout Recording) -> Void) {
        guard let i = recordings.firstIndex(where: { $0.id == id }) else { return }
        change(&recordings[i])
        save(recordings[i])
    }

    func rename(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update(id) { $0.title = trimmed }
    }

    func editTranscript(_ id: UUID, _ change: (inout Transcript) -> Void) {
        guard var transcript = transcripts[id] else { return }
        change(&transcript)
        transcripts[id] = transcript
        try? save(transcript, for: id)
        update(id) { $0.speakerCount = transcript.speakers.count }
    }

    /// Makes the folder and the record before the first sample is captured,
    /// so a crash mid-meeting leaves something to recover.
    func beginRecording() -> Recording {
        // The captions need the recogniser now; a file pass gives it up at its
        // next second and goes back in the queue.
        worker?.cancel()
        let now = Date()
        let r = Recording(
            id: UUID(), title: Format.defaultTitle(for: now), created: now, duration: 0,
            audioFile: "capture.caf", status: .recording)
        try? FileManager.default.createDirectory(at: folder(r.id), withIntermediateDirectories: true)
        recordings.insert(r, at: 0)
        save(r)
        capturing = r.id
        return r
    }

    /// `words` are the live captions' words with their timings, when the
    /// captions heard everything; the full pass then only adds speakers.
    func finishRecording(_ id: UUID, duration: Double, liveText: String?, words: [Word]?) {
        if let words {
            try? encoder.encode(words).write(to: wordsURL(id), options: .atomic)
        }
        update(id) {
            $0.duration = duration
            $0.liveText = liveText?.isEmpty == false ? liveText : nil
            $0.preview = $0.liveText.map { String($0.prefix(140)) }
            $0.status = .queued
        }
        if capturing == id { capturing = nil }
    }

    /// For a recording that never got going (the microphone failed to start).
    func discardRecording(_ id: UUID) {
        delete(id)
        if capturing == id { capturing = nil }
    }

    private func wordsURL(_ id: UUID) -> URL {
        folder(id).appendingPathComponent("words.json")
    }

    func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: folder(id))
        recordings.removeAll { $0.id == id }
        transcripts[id] = nil
        progress[id] = nil
    }

    /// Copies audio (or the soundtrack of a video) in from Files and queues it.
    func importFile(_ source: URL) async throws -> UUID {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let id = UUID()
        let dir = folder(id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            let fileName = try await AudioFiles.importAudio(from: source, into: dir)
            let seconds = AudioFiles.duration(of: dir.appendingPathComponent(fileName))
            let r = Recording(
                id: id, title: source.deletingPathExtension().lastPathComponent, created: Date(),
                duration: seconds, audioFile: fileName, status: .queued)
            recordings.insert(r, at: 0)
            save(r)
            return id
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
    }

    func retry(_ id: UUID) {
        update(id) { $0.status = .queued }
    }

    // MARK: Transcription queue

    /// Works through queued recordings oldest first, one at a time. Safe to
    /// call whenever something might have changed; it does nothing if a pass
    /// is already running or the models aren't loaded yet.
    func processPending(using engine: Transcribing) {
        guard engine.isReady, capturing == nil, appIsActive else { return }
        if let worker, !worker.isCancelled { return }
        let previous = worker  // a cancelled run winds down first
        runs += 1
        let run = runs
        isWorking = true
        worker = Task { [weak self] in
            await previous?.value
            while !Task.isCancelled, let self, self.appIsActive, self.capturing == nil,
                  let next = self.recordings.last(where: { $0.status == .queued })
            {
                await self.process(next.id, engine: engine)
            }
            guard let self, self.runs == run else { return }
            self.worker = nil
            self.isWorking = false
        }
    }

    private func process(_ id: UUID, engine: Transcribing) async {
        guard let recording = recording(id) else { return }
        update(id) { $0.status = .processing }
        progress[id] = 0
        defer { progress[id] = nil }

        do {
            let url = audioURL(recording)
            let report: @Sendable (Double) -> Void = { [weak self] fraction in
                Task { @MainActor [weak self] in self?.progress[id] = fraction }
            }
            let words: [Word]
            let turns: [SpeakerTurn]
            if let data = try? Data(contentsOf: wordsURL(id)),
               let heard = try? decoder.decode([Word].self, from: data)
            {
                words = heard
                turns = heard.isEmpty ? [] : try await engine.diarize(url, progress: report)
            } else {
                let result = try await engine.transcribe(url, progress: report)
                words = result.words
                turns = result.turns
            }
            let transcript = TranscriptBuilder.build(words: words, turns: turns)
            try save(transcript, for: id)
            try? FileManager.default.removeItem(at: wordsURL(id))
            transcripts[id] = transcript
            update(id) {
                $0.status = .ready
                $0.speakerCount = transcript.speakers.count
                $0.preview = transcript.paragraphs.first.map { String($0.text.prefix(140)) }
            }
            await compressCapture(id)
        } catch is CancellationError {
            update(id) { $0.status = .queued }
        } catch {
            let active = appIsActive
            update(id) { $0.status = active ? .failed(error.localizedDescription) : .queued }
        }
    }

    /// The capture is 16-bit PCM so it survives a crash. Once it's
    /// transcribed it gets re-encoded as AAC — about a twelfth of the size.
    private func compressCapture(_ id: UUID) async {
        guard let recording = recording(id), recording.audioFile.hasSuffix(".caf") else { return }
        let source = audioURL(recording)
        let target = folder(id).appendingPathComponent("audio.m4a")
        do {
            try await Task.detached(priority: .utility) {
                try AudioFiles.compress(source, to: target)
            }.value
            update(id) { $0.audioFile = "audio.m4a" }
            try? FileManager.default.removeItem(at: source)
        } catch {
            try? FileManager.default.removeItem(at: target)
        }
    }

    // MARK: Search

    /// Reads every transcript once, the first time the user searches.
    func prepareSearch() async {
        guard !searchReady else { return }
        let missing = recordings.filter { transcripts[$0.id] == nil && $0.status == .ready }.map(\.id)
        let root = root
        let loaded: [(UUID, Transcript)] = await Task.detached(priority: .userInitiated) {
            let d = JSONDecoder()
            d.dateDecodingStrategy = .iso8601
            return missing.compactMap { id in
                let url = root.appendingPathComponent(id.uuidString).appendingPathComponent("transcript.json")
                guard let data = try? Data(contentsOf: url),
                      let t = try? d.decode(Transcript.self, from: data) else { return nil }
                return (id, t)
            }
        }.value
        for (id, t) in loaded where transcripts[id] == nil { transcripts[id] = t }
        searchReady = true
    }

    func search(_ query: String) -> [SearchHit] {
        recordings.flatMap { Search.hits(query: query, recording: $0, transcript: transcripts[$0.id]) }
    }
}
