import SwiftUI
import UIKit

/// The captions screen. Recording starts the moment it appears — the start of
/// a meeting is the part you can't get back — and the captions take most of
/// the screen, newest at the bottom.
@MainActor
struct RecordView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Library.self) private var library
    @Environment(SpeechEngine.self) private var engine
    @State private var recorder = Recorder()
    @State private var live: LiveSession?
    @State private var recordingID: UUID?
    @State private var problem: String?
    @State private var stopping = false
    /// Off while the reader has scrolled back; "Back to live" turns it on again.
    @State private var following = true
    var onFinish: (UUID) -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            if recorder.isInterrupted {
                Label("Paused by a call or another app — picks up when it ends", systemImage: "pause.circle")
                    .font(.subheadline)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            Divider()
            captions
            Divider()
            controls
                .padding(.vertical, 12)
        }
        .appTextSize()
        .task { await begin() }
        // Captions are no use behind a locked screen.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var header: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Circle().fill(.primary).frame(width: 10, height: 10)
                Text(Format.clock(recorder.elapsed))
                    .font(.title3.weight(.medium).monospacedDigit())
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Recording, \(Format.length(recorder.elapsed))")
            LevelTrace(levels: Array(recorder.levels.suffix(20)), height: 22)
            Spacer(minLength: 4)
            TextSizeButtons()
        }
        // The header is chrome: past this size it would push the captions off screen.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var captions: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    if let problem {
                        Text(problem).font(.title3)
                    } else if let paragraphs = live?.captions.paragraphs, !paragraphs.isEmpty {
                        ForEach(paragraphs.indices, id: \.self) { i in
                            Text(paragraphs[i])
                                .font(Theme.caption)
                                .lineSpacing(4)
                                // The paragraph being spoken is full strength; the rest step back.
                                .foregroundStyle(i == paragraphs.count - 1 ? Color.primary : Color.primary.opacity(0.62))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else if recordingID != nil {
                        Text(live?.isListening == true
                             ? "Listening…"
                             : "Getting the speech model ready. The captions will catch up in a moment.")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(20)
            }
            .defaultScrollAnchor(.bottom)
            .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { _ in following = false })
            .onChange(of: live?.captions.text) {
                if following { proxy.scrollTo("end", anchor: .bottom) }
            }
            .overlay(alignment: .bottom) {
                if !following {
                    Button {
                        following = true
                        withAnimation { proxy.scrollTo("end", anchor: .bottom) }
                    } label: {
                        Label("Back to live", systemImage: "arrow.down")
                            .font(.headline)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                            .background(.regularMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 12)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                }
            }
        }
    }

    @ViewBuilder private var controls: some View {
        if problem != nil {
            Button("Close") { dismiss() }
                .buttonStyle(.bordered)
        } else {
            Button {
                Task { await stop() }
            } label: {
                VStack(spacing: 6) {
                    ZStack {
                        Circle().strokeBorder(.primary, lineWidth: 4).frame(width: 72, height: 72)
                        if stopping {
                            ProgressView()
                        } else {
                            RoundedRectangle(cornerRadius: 6).fill(.primary).frame(width: 26, height: 26)
                        }
                    }
                    Text(stopping ? "Finishing…" : "Stop")
                        .font(.headline)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(recordingID == nil || stopping)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .accessibilityLabel("Stop recording")
        }
    }

    private func begin() async {
        guard recordingID == nil, problem == nil else { return }
        guard await Recorder.requestPermission() else {
            problem = "Verbatim needs the microphone. Turn it on in Settings › Apps › Verbatim."
            return
        }
        let recording = library.beginRecording()
        let session = engine.makeLiveSession()
        do {
            try recorder.start(writingTo: library.audioURL(recording)) { buffer in
                session.append(buffer)
            }
        } catch {
            library.discardRecording(recording.id)
            problem = "Couldn't start recording: \(error.localizedDescription)"
            return
        }
        recordingID = recording.id
        live = session
        session.start()
    }

    private func stop() async {
        guard let id = recordingID, let live, !stopping else { return }
        stopping = true
        let seconds = recorder.stop()
        let heard = await live.finish()
        library.finishRecording(id, duration: seconds, liveText: heard.text, words: heard.words)
        library.processPending(using: engine)
        dismiss()
        onFinish(id)
    }
}

struct LevelTrace: View {
    let levels: [Float]
    var height: CGFloat = 44

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(levels.indices, id: \.self) { i in
                Capsule()
                    .fill(.primary)
                    .frame(width: 3, height: max(3, CGFloat(levels[i]) * height))
            }
        }
        .frame(height: height)
        .animation(.linear(duration: 0.08), value: levels)
        .accessibilityHidden(true)
    }
}

/// A− / A+ for the whole app. The glyphs are fixed sizes so the two buttons
/// always read as small and large, whatever the text size.
@MainActor
struct TextSizeButtons: View {
    @AppStorage(TextSize.key) private var step = TextSize.standard

    var body: some View {
        HStack(spacing: 6) {
            Button { step = max(step - 1, 0) } label: {
                Text("A").font(.system(size: 16, weight: .semibold)).frame(width: 40, height: 40)
            }
            .disabled(step <= 0)
            .accessibilityLabel("Smaller text")
            Button { step = min(step + 1, TextSize.steps.count - 1) } label: {
                Text("A").font(.system(size: 26, weight: .semibold)).frame(width: 40, height: 40)
            }
            .disabled(step >= TextSize.steps.count - 1)
            .accessibilityLabel("Larger text")
        }
        .buttonStyle(.bordered)
    }
}
