import SwiftUI
import UniformTypeIdentifiers

struct Route: Hashable {
    var id: UUID
    var paragraph: Int?
    var time: Double?
    var query: String?
}

@MainActor
struct LibraryView: View {
    @Environment(Library.self) private var library
    @Environment(SpeechEngine.self) private var engine
    @State private var path: [Route] = []
    @State private var query = ""
    @State private var isRecording = false
    @State private var isImporting = false
    @State private var showingAbout = false
    @State private var importError: String?
    @State private var pendingDelete: Recording?

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle("Verbatim")
                .searchable(text: $query, prompt: "Search every transcript")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { showingAbout = true } label: { Image(systemName: "info.circle") }
                            .accessibilityLabel("About")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { isImporting = true } label: { Image(systemName: "square.and.arrow.down") }
                            .accessibilityLabel("Import audio or video")
                    }
                }
                .navigationDestination(for: Route.self) { TranscriptView(route: $0) }
                .safeAreaInset(edge: .bottom) {
                    if query.isEmpty {
                        RecordButton { isRecording = true }
                            .padding(.bottom, 4)
                    }
                }
        }
        .fullScreenCover(isPresented: $isRecording) {
            RecordView { id in path = [Route(id: id)] }
                .appTextSize()
        }
        .fileImporter(
            isPresented: $isImporting, allowedContentTypes: [.audio, .movie], allowsMultipleSelection: true
        ) { result in
            guard case .success(let urls) = result else { return }
            Task { await importFiles(urls) }
        }
        .sheet(isPresented: $showingAbout) { AboutView().appTextSize() }
        .alert(
            "Couldn't import", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
        .confirmationDialog(
            "Delete this recording?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible, presenting: pendingDelete
        ) { recording in
            Button("Delete Recording and Transcript", role: .destructive) { library.delete(recording.id) }
        } message: { recording in
            Text("“\(recording.title)” will be removed from this iPhone.")
        }
        .task(id: query.isEmpty) {
            if !query.isEmpty { await library.prepareSearch() }
        }
    }

    @ViewBuilder private var content: some View {
        if !query.isEmpty {
            SearchResults(query: query)
        } else if library.recordings.isEmpty {
            ContentUnavailableView {
                Label("No recordings yet", systemImage: "waveform")
            } description: {
                Text("Tap the button below to record. Everything is transcribed on this iPhone.")
            }
        } else {
            List {
                if case .failed(let message) = engine.phase {
                    EngineProblem(message: message)
                }
                ForEach(library.recordings) { recording in
                    NavigationLink(value: Route(id: recording.id)) {
                        RecordingRow(recording: recording)
                    }
                    .swipeActions {
                        Button(role: .destructive) { pendingDelete = recording } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    private func importFiles(_ urls: [URL]) async {
        var failed: [String] = []
        for url in urls {
            do { _ = try await library.importFile(url) } catch { failed.append(url.lastPathComponent) }
        }
        library.processPending(using: engine)
        if !failed.isEmpty {
            importError = "Verbatim couldn't read the audio in \(failed.joined(separator: ", "))."
        }
    }
}

@MainActor
private struct EngineProblem: View {
    @Environment(SpeechEngine.self) private var engine
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("The speech models didn't load", systemImage: "exclamationmark.triangle")
                .font(.subheadline.weight(.semibold))
            Text(message).font(.footnote).foregroundStyle(.secondary)
            Button("Try again") { Task { await engine.prepare() } }
                .buttonStyle(.bordered)
        }
        .padding(.vertical, 6)
    }
}

@MainActor
struct RecordingRow: View {
    @Environment(Library.self) private var library
    @Environment(SpeechEngine.self) private var engine
    let recording: Recording

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(recording.title)
                .font(.headline)
                .lineLimit(1)
            Text(meta)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            status
        }
        .padding(.vertical, 4)
    }

    private var meta: String {
        var parts = [
            recording.created.formatted(date: .abbreviated, time: .shortened),
            Format.length(recording.duration),
        ]
        if let n = recording.speakerCount, n > 1 { parts.append("\(n) speakers") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var status: some View {
        switch recording.status {
        case .recording:
            Text("Recording…").font(.subheadline.weight(.medium))
        case .queued:
            Text(engine.isReady ? "Waiting to transcribe" : "Transcribes once the models have loaded")
                .font(.subheadline).foregroundStyle(.secondary)
        case .processing:
            ProgressView(value: library.progress[recording.id] ?? 0) {
                Text("Transcribing").font(.subheadline)
            }
        case .failed:
            Label("Couldn't transcribe — open to retry", systemImage: "exclamationmark.triangle")
                .font(.subheadline)
        case .ready:
            if let preview = recording.preview {
                Text(preview)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }
}

@MainActor
private struct SearchResults: View {
    @Environment(Library.self) private var library
    let query: String

    var body: some View {
        let groups = grouped(library.search(query))
        if !library.searchReady {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if groups.isEmpty {
            ContentUnavailableView.search(text: query)
        } else {
            List {
                ForEach(groups, id: \.0.id) { recording, hits in
                    Section(recording.title) {
                        ForEach(hits) { hit in
                            NavigationLink(value: Route(id: hit.recordingID, paragraph: hit.paragraphID, time: hit.time, query: query)) {
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    if let time = hit.time {
                                        Text(Format.clock(time))
                                            .font(.subheadline.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    highlighted(hit.snippet, matching: query)
                                        .font(.subheadline)
                                        .lineLimit(3)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    private func grouped(_ hits: [SearchHit]) -> [(Recording, [SearchHit])] {
        var order: [UUID] = []
        var byRecording: [UUID: [SearchHit]] = [:]
        for hit in hits {
            if byRecording[hit.recordingID] == nil { order.append(hit.recordingID) }
            byRecording[hit.recordingID, default: []].append(hit)
        }
        return order.compactMap { id in library.recording(id).map { ($0, byRecording[id] ?? []) } }
    }
}

/// Circle = record, everywhere in the app; the stop control is a square.
@MainActor
struct RecordButton: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    Circle().strokeBorder(.primary, lineWidth: 4).frame(width: 76, height: 76)
                    Circle().fill(.primary).frame(width: 60, height: 60)
                }
                Text("Record").font(.headline)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityLabel("Record")
        .frame(maxWidth: .infinity)
    }
}

@MainActor
struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Verbatim records and transcribes on this iPhone. Once the models are downloaded it never uses the network. Recordings and transcripts are ordinary files in Files › On My iPhone › Verbatim.")
                }
                Section {
                    HStack {
                        Text("Text size")
                        Spacer()
                        TextSizeButtons()
                    }
                } footer: {
                    Text("Also on the captions screen. Never smaller than the iPhone's own Larger Text setting.")
                }
                Section("Open-source models and code") {
                    credit(
                        "Parakeet Unified",
                        "Streaming speech recognition. NVIDIA parakeet-unified-en-0.6b; Core ML conversion by Fluid Inference. CC-BY-4.0.",
                        "https://huggingface.co/FluidInference/parakeet-unified-en-0.6b-coreml")
                    credit(
                        "Speaker diarization",
                        "pyannote speaker-diarization-community-1, WeSpeaker embeddings and BUT Speech@FIT PLDA; modified Core ML conversions by Fluid Inference. CC-BY-4.0.",
                        "https://huggingface.co/FluidInference/speaker-diarization-coreml")
                    credit(
                        "FluidAudio",
                        "On-device inference on the Neural Engine. Apache-2.0.",
                        "https://github.com/FluidInference/FluidAudio")
                }
            }
            .navigationTitle("About")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func credit(_ name: String, _ detail: String, _ link: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
            if let url = URL(string: link) {
                Link(link.replacingOccurrences(of: "https://", with: ""), destination: url)
                    .font(.footnote)
            }
        }
        .padding(.vertical, 2)
    }
}
