import SwiftUI
import UIKit

@MainActor
struct TranscriptView: View {
    @Environment(Library.self) private var library
    @Environment(SpeechEngine.self) private var engine
    let route: Route
    @State private var player = Player()
    @State private var editingSpeaker: Speaker?
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var share: ShareFile?
    @State private var focused = false

    private var transcript: Transcript? { library.transcripts[route.id] }

    var body: some View {
        if let recording = library.recording(route.id) {
            page(recording)
        } else {
            ContentUnavailableView("Recording deleted", systemImage: "trash")
        }
    }

    private func page(_ recording: Recording) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    header(recording)
                    StatusBanner(recording: recording)
                    paragraphs(recording)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .task(id: transcript != nil) {
                // Arriving from search: put the hit in the middle of the screen.
                guard !focused, let pid = route.paragraph, transcript != nil else { return }
                focused = true
                try? await Task.sleep(nanoseconds: 150_000_000)  // let the lazy stack lay out
                withAnimation { proxy.scrollTo(pid, anchor: .center) }
            }
        }
        .safeAreaInset(edge: .bottom) { PlayerBar(player: player) }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { menu(recording) }
        .task { library.loadTranscript(route.id) }
        .task(id: recording.audioFile) {
            player.load(library.audioURL(recording))
            if let time = route.time, player.currentTime == 0 { player.seek(to: time) }
        }
        .onDisappear { player.pause() }
        .sheet(item: $editingSpeaker) { speaker in
            SpeakerSheet(
                speaker: speaker,
                others: transcript?.speakers.filter { $0.id != speaker.id } ?? [],
                onRename: { name in library.editTranscript(route.id) { $0.rename(speaker: speaker.id, to: name) } },
                onMerge: { target in library.editTranscript(route.id) { $0.merge(speaker: speaker.id, into: target) } })
            .appTextSize()
        }
        .sheet(item: $share) { file in
            ActivityView(url: file.url).presentationDetents([.medium, .large])
        }
        .alert("Rename recording", isPresented: $renaming) {
            TextField("Title", text: $newTitle)
            Button("Cancel", role: .cancel) {}
            Button("Save") { library.rename(route.id, to: newTitle) }
        }
    }

    private func header(_ recording: Recording) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                newTitle = recording.title
                renaming = true
            } label: {
                Text(recording.title)
                    .font(.system(.title, design: .serif).weight(.semibold))
                    .multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Renames the recording")

            Text(meta(recording))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private func meta(_ recording: Recording) -> String {
        var parts = [
            recording.created.formatted(date: .complete, time: .shortened),
            Format.length(recording.duration),
        ]
        if let n = transcript?.speakers.count, n > 1 { parts.append("\(n) speakers") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func paragraphs(_ recording: Recording) -> some View {
        if let transcript {
            if transcript.paragraphs.isEmpty {
                Text("No speech was found in this recording.").foregroundStyle(.secondary)
            } else {
                // Nothing is marked until playback has started.
                let active = player.isPlaying || player.currentTime > 0
                    ? transcript.paragraphIndex(at: player.currentTime) : nil
                ForEach(transcript.paragraphs) { p in
                    ParagraphView(
                        paragraph: p,
                        speaker: transcript.speaker(p.speaker),
                        speakers: transcript.speakers,
                        isActive: p.id == active,
                        query: route.query,
                        onPlay: { player.play(from: p.start) },
                        onSpeaker: { editingSpeaker = transcript.speaker(p.speaker) },
                        onReassign: { target in
                            library.editTranscript(route.id) { $0.reassign(paragraph: p.id, to: target) }
                        })
                    .id(p.id)
                }
            }
        } else if let live = recording.liveText {
            Text(live)
                .font(Theme.transcript)
                .lineSpacing(4)
                .foregroundStyle(.secondary)
        }
    }

    private func menu(_ recording: Recording) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button {
                    newTitle = recording.title
                    renaming = true
                } label: { Label("Rename", systemImage: "pencil") }
                Section("Share") {
                    Button { share = export(.text, recording) } label: {
                        Label("Transcript", systemImage: "doc.plaintext")
                    }
                    .disabled(transcript == nil)
                    Button { share = export(.subtitles, recording) } label: {
                        Label("Subtitles (.srt)", systemImage: "captions.bubble")
                    }
                    .disabled(transcript == nil)
                    Button { share = export(.audio, recording) } label: {
                        Label("Audio", systemImage: "waveform")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("More")
        }
    }

    private enum ExportKind { case text, subtitles, audio }

    /// Shared files are named after the recording, not "audio.m4a".
    private func export(_ kind: ExportKind, _ recording: Recording) -> ShareFile? {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("Share", isDirectory: true)
        try? fm.removeItem(at: dir)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = Format.fileName(recording.title)
        do {
            switch kind {
            case .text:
                guard let transcript else { return nil }
                let url = dir.appendingPathComponent(base + ".txt")
                let text = Exporter.plainText(
                    title: recording.title, date: recording.created, duration: recording.duration,
                    transcript: transcript)
                try text.write(to: url, atomically: true, encoding: .utf8)
                return ShareFile(url: url)
            case .subtitles:
                guard let transcript else { return nil }
                let url = dir.appendingPathComponent(base + ".srt")
                try Exporter.srt(transcript: transcript).write(to: url, atomically: true, encoding: .utf8)
                return ShareFile(url: url)
            case .audio:
                let source = library.audioURL(recording)
                let url = dir.appendingPathComponent(base + "." + source.pathExtension)
                // A hard link costs no space; copy if the system refuses one.
                do { try fm.linkItem(at: source, to: url) } catch { try fm.copyItem(at: source, to: url) }
                return ShareFile(url: url)
            }
        } catch {
            return nil
        }
    }
}

@MainActor
private struct StatusBanner: View {
    @Environment(Library.self) private var library
    @Environment(SpeechEngine.self) private var engine
    let recording: Recording

    var body: some View {
        switch recording.status {
        case .queued:
            banner {
                Text(engine.isReady ? "Waiting to transcribe…" : "Transcribes once the speech models have loaded.")
            }
        case .processing:
            banner {
                ProgressView(value: library.progress[recording.id] ?? 0) {
                    Text(recording.liveText == nil ? "Transcribing" : "Finishing the transcript")
                }
            }
        case .failed(let message):
            banner {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Couldn't transcribe", systemImage: "exclamationmark.triangle")
                        .font(.subheadline.weight(.semibold))
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                    Button("Try again") {
                        library.retry(recording.id)
                        library.processPending(using: engine)
                    }
                    .buttonStyle(.bordered)
                }
            }
        case .recording, .ready:
            EmptyView()
        }
    }

    private func banner(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 12))
    }
}

@MainActor
private struct ParagraphView: View {
    let paragraph: Paragraph
    let speaker: Speaker
    let speakers: [Speaker]
    let isActive: Bool
    let query: String?
    var onPlay: () -> Void
    var onSpeaker: () -> Void
    var onReassign: (Int?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button(action: onSpeaker) {
                    Text(speaker.displayName).font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Rename this speaker")
                Text(Format.clock(paragraph.start))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            highlighted(paragraph.text, matching: query)
                .font(Theme.transcript)
                .lineSpacing(4)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 14)
        .overlay(alignment: .leading) {
            Capsule().fill(Theme.link).frame(width: 3).opacity(isActive ? 1 : 0)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onPlay)
        .contextMenu {
            Button(action: onPlay) { Label("Play from Here", systemImage: "play") }
            Button {
                UIPasteboard.general.string = paragraph.text
            } label: { Label("Copy", systemImage: "doc.on.doc") }
            Menu {
                ForEach(speakers.filter { $0.id != speaker.id }) { other in
                    Button(other.displayName) { onReassign(other.id) }
                }
                Button("New Speaker") { onReassign(nil) }
            } label: { Label("Change Speaker", systemImage: "person.2") }
        }
    }
}

@MainActor
private struct SpeakerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let speaker: Speaker
    let others: [Speaker]
    var onRename: (String) -> Void
    var onMerge: (Int) -> Void
    @State private var name: String

    init(speaker: Speaker, others: [Speaker], onRename: @escaping (String) -> Void, onMerge: @escaping (Int) -> Void) {
        self.speaker = speaker
        self.others = others
        self.onRename = onRename
        self.onMerge = onMerge
        _name = State(initialValue: speaker.name ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(speaker.displayName, text: $name)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                        .onSubmit { save() }
                } footer: {
                    Text("Names every paragraph in this voice.")
                }
                if !others.isEmpty {
                    Section {
                        ForEach(others) { other in
                            Button(other.displayName) {
                                onMerge(other.id)
                                dismiss()
                            }
                        }
                    } header: {
                        Text("Same person as")
                    } footer: {
                        Text("For when one person was heard as two voices.")
                    }
                }
            }
            .navigationTitle(speaker.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        onRename(name)
        dismiss()
    }
}

@MainActor
private struct PlayerBar: View {
    let player: Player
    @State private var scrubbing: Double?

    var body: some View {
        VStack(spacing: 6) {
            Slider(
                value: Binding(get: { scrubbing ?? player.currentTime }, set: { scrubbing = $0 }),
                in: 0...max(player.duration, 1),
                onEditingChanged: { editing in
                    if !editing, let target = scrubbing {
                        player.seek(to: target)
                        scrubbing = nil
                    }
                })
            .tint(Theme.link)  // linked to the active paragraph's bar
            .accessibilityLabel("Position")

            HStack {
                Text(Format.clock(scrubbing ?? player.currentTime))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Spacer()
                Button { player.skip(by: -15) } label: { Image(systemName: "gobackward.15") }
                    .accessibilityLabel("Back 15 seconds")
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title)
                        .frame(minWidth: 56, minHeight: 44)
                }
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                Button { player.skip(by: 15) } label: { Image(systemName: "goforward.15") }
                    .accessibilityLabel("Forward 15 seconds")
                Spacer()
                Button { player.cycleRate() } label: {
                    Text(player.rate == 1 ? "1×" : String(format: "%g×", player.rate))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .fixedSize()
                }
                .accessibilityLabel("Playback speed")
            }
            .font(.title3)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 6)
        // Chrome, not reading matter: capped so the controls still fit on one row.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .background(.bar)
    }
}
