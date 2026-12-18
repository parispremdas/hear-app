import SwiftUI
import UIKit

/// The whole app, once the model is installed: captions, newest at the
/// bottom, and the buttons to start, pause and stop.
@MainActor
struct ListenView: View {
    @Environment(SpeechEngine.self) private var engine
    @Environment(Captioner.self) private var captioner
    /// Off while the reader has scrolled back; "Back to live" turns it on again.
    @State private var following = true
    @State private var showingAbout = false
    @State private var showingMenu = false
    @State private var document: HearDocument?
    @State private var didAutoStart = false

    var body: some View {
        // Every row is pinned to the screen's width, so nothing — however
        // large the text — can widen the layout and push it off the sides.
        GeometryReader { screen in
            ZStack {
                VStack(spacing: 0) {
                    header
                        .frame(width: screen.size.width)
                    Divider()
                    captionArea
                        .frame(width: screen.size.width)
                        .overlay(alignment: .topTrailing) {
                            if showingMenu { menu(width: screen.size.width) }
                        }
                    Divider()
                    controls
                        .frame(width: screen.size.width)
                        .padding(.vertical, 14)
                }
                if showingAbout {
                    AboutPanel(open: { document = $0 }, close: { showingAbout = false })
                        .frame(width: screen.size.width)
                        .transition(.opacity)
                }
                if let document {
                    DocumentPanel(document: document) { self.document = nil }
                        .frame(width: screen.size.width)
                        .transition(.opacity)
                }
            }
            .frame(width: screen.size.width, height: screen.size.height)
        }
        .animation(.easeInOut(duration: 0.2), value: showingAbout)
        .animation(.easeInOut(duration: 0.15), value: showingMenu)
        .animation(.easeInOut(duration: 0.2), value: document)
        .task {
            // Listening first: the app opens straight into captions.
            if Demo.panel == "menu" { showingMenu = true }
            if Demo.panel == "about" { showingAbout = true }
            if Demo.panel == "privacy" { document = .privacy }
            if Demo.panel == "licences" { document = .licences }
            guard !didAutoStart, !Demo.isOn else { return }
            didAutoStart = true
            if captioner.state == .idle { await captioner.listen() }
        }
        .onChange(of: captioner.state, initial: true) { _, state in
            // Captions are no use behind a locked screen.
            UIApplication.shared.isIdleTimerDisabled = state == .listening
            if state == .listening { following = true }
        }
        .onChange(of: engine.phase) { _, phase in
            // No model, no captions: don't leave the microphone running for nothing.
            if case .failed = phase { captioner.stop() }
        }
    }

    /// Chrome: fixed size. On a 320-point screen it has 288 points inside its
    /// margins and needs 274 with the level meter (dot 10, meter 78, A−/A+ 94,
    /// menu 44, gaps 48). If it ever doesn't fit, the meter goes before
    /// anything overflows.
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            headerRow(showLevels: true)
            headerRow(showLevels: false)
        }
        .chrome()
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func headerRow(showLevels: Bool) -> some View {
        HStack(spacing: 10) {
            switch captioner.state {
            case .listening:
                Circle().fill(.primary).frame(width: 10, height: 10)
                    .accessibilityLabel("Listening")
                if showLevels {
                    LevelTrace(levels: Array(captioner.levels.suffix(16)), height: 22)
                }
            case .paused:
                Label("Paused", systemImage: "pause.fill")
                    .font(.headline)
                    .lineLimit(1)
            case .idle:
                Text("Hear").font(.title3.weight(.semibold)).lineLimit(1)
            }
            Spacer(minLength: 8)
            TextSizeButtons()
            Button { showingMenu.toggle() } label: {
                Image(systemName: "line.3.horizontal").font(.system(size: 20, weight: .semibold))
            }
            .buttonStyle(KeyButtonStyle())
            .accessibilityLabel("Menu")
        }
    }

    private var captionArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    if let problem = captioner.problem {
                        Text(problem).font(.title3)
                    }
                    let paragraphs = captioner.captions.paragraphs
                    if case .failed(let message) = engine.phase {
                        modelProblem(message)
                    } else if paragraphs.isEmpty, captioner.problem == nil {
                        Text(placeholder)
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(paragraphs.indices, id: \.self) { i in
                        Text(paragraphs[i])
                            .font(Theme.caption)
                            .lineSpacing(4)
                            .foregroundStyle(emphasis(i, of: paragraphs.count))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(20)
            }
            .defaultScrollAnchor(.bottom)
            .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { _ in
                if captioner.state == .listening { following = false }
            })
            .onChange(of: captioner.captions) {
                if following { proxy.scrollTo("end", anchor: .bottom) }
            }
            .overlay(alignment: .bottom) {
                if captioner.state == .listening, !following {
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
                    .chrome()
                }
            }
        }
    }

    private func modelProblem(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("The speech model didn't load.")
                .font(.title3.weight(.semibold))
            Text(message)
                .foregroundStyle(.secondary)
            Button("Try again") {
                captioner.stop()
                Task { await captioner.listen() }
            }
            .font(.headline)
            .buttonStyle(.bordered)
            .chrome()
        }
    }

    /// Drawn inside the app rather than as a system menu, so it turns upside
    /// down with everything else. Tapping anywhere outside closes it.
    private func menu(width: CGFloat) -> some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture { showingMenu = false }
            VStack(alignment: .leading, spacing: 0) {
                AppearanceSwitch()
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                Divider()
                menuRow("About Hear", systemImage: "info.circle") {
                    showingMenu = false
                    showingAbout = true
                }
                Divider()
                menuRow("Privacy Policy", systemImage: "hand.raised") {
                    showingMenu = false
                    document = .privacy
                }
            }
            .font(.headline)
            .lineLimit(1)
            .frame(width: min(280, width - 24))
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.25)))
            .padding(.top, 8)
            .padding(.trailing, 12)
            .chrome()
        }
        .transition(.opacity)
    }

    private func menuRow(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var placeholder: String {
        switch captioner.state {
        case .idle:
            return "Tap Start, then point the phone at the person speaking. Hold it upside down if that's easier — the screen turns with it."
        case .listening:
            return captioner.isWarmingUp
                ? "Getting the speech model ready. The words will catch up in a moment."
                : "Listening…"
        case .paused:
            return "Paused."
        }
    }

    /// While listening, the paragraph being spoken is full strength and the
    /// rest step back. Paused, it's all there to read.
    private func emphasis(_ i: Int, of count: Int) -> Color {
        captioner.state == .listening && i < count - 1 ? Color.primary.opacity(0.62) : Color.primary
    }

    @ViewBuilder private var controls: some View {
        HStack(spacing: 56) {
            switch captioner.state {
            case .idle:
                RoundButton(title: "Start", systemImage: "ear", prominent: true) {
                    Task { await captioner.listen() }
                }
            case .listening:
                RoundButton(title: "Pause", systemImage: "pause.fill") { captioner.pause() }
                RoundButton(title: "Stop", systemImage: "stop.fill") { captioner.stop() }
            case .paused:
                RoundButton(title: "Resume", systemImage: "ear", prominent: true) {
                    Task { await captioner.listen() }
                }
                RoundButton(title: "Stop", systemImage: "stop.fill") { captioner.stop() }
            }
        }
        .chrome()
    }
}

/// A large labelled circle. The prominent one (Start, Resume) is filled, so
/// it stands out by value as well as shape.
@MainActor
struct RoundButton: View {
    let title: String
    let systemImage: String
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    if prominent {
                        Circle().fill(.primary).frame(width: 72, height: 72)
                        Image(systemName: systemImage)
                            .font(.title)
                            .foregroundStyle(Color(uiColor: .systemBackground))
                    } else {
                        Circle().strokeBorder(.primary, lineWidth: 3).frame(width: 72, height: 72)
                        Image(systemName: systemImage).font(.title)
                    }
                }
                Text(title).font(.headline).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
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

/// Shown inside the app rather than as a system sheet, so it turns upside
/// down with everything else.
@MainActor
struct AboutPanel: View {
    var open: (HearDocument) -> Void
    var close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("About Hear").font(.headline)
                Spacer()
                Button("Done", action: close).font(.headline)
            }
            .lineLimit(1)
            .padding(16)
            .chrome()
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("Hear shows what people say as live captions. It all happens on this iPhone: nothing is recorded, nothing is saved, and nothing leaves the phone. When you press Stop, the words are gone.")
                    Text("Point the phone at whoever is speaking. If you hold it upside down, the screen turns so you can still read it.")
                    VStack(spacing: 14) {
                        HStack {
                            Text("Text size")
                            Spacer()
                            TextSizeButtons()
                        }
                        AppearanceSwitch()
                    }
                    .font(.headline)
                    .lineLimit(1)
                    .chrome()
                    VStack(alignment: .leading, spacing: 14) {
                        documentRow(.privacy)
                        documentRow(.licences)
                    }
                    .chrome()
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Credits").font(.headline)
                        credit(
                            "Parakeet Unified",
                            "Speech recognition model by NVIDIA, as a Core ML conversion by Fluid Inference. Licensed by NVIDIA Corporation under the NVIDIA Open Model License.",
                            "https://huggingface.co/FluidInference/parakeet-unified-en-0.6b-coreml")
                        credit(
                            "FluidAudio",
                            "On-device inference on the Neural Engine. Apache-2.0.",
                            "https://github.com/FluidInference/FluidAudio")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
        }
        .background(Color(uiColor: .systemBackground))
    }

    private func documentRow(_ document: HearDocument) -> some View {
        Button { open(document) } label: {
            HStack {
                Text(document.title).font(.headline)
                Spacer()
                Image(systemName: "chevron.right").font(.subheadline.weight(.semibold))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func credit(_ name: String, _ detail: String, _ link: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.subheadline.weight(.semibold))
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
            if let url = URL(string: link) {
                Link(link.replacingOccurrences(of: "https://", with: ""), destination: url)
                    .font(.footnote)
            }
        }
    }
}

/// The privacy policy and licences, bundled with the app so they read offline.
enum HearDocument: String {
    case privacy = "Privacy"
    case licences = "Licences"

    var title: String { self == .privacy ? "Privacy Policy" : "Open-Source Licenses" }
}

/// One document, shown inside the app so it turns upside down with everything
/// else. The privacy policy follows the reader's text size. The licences are
/// 80 KB of legal text, so they stay at a fixed size.
@MainActor
struct DocumentPanel: View {
    let document: HearDocument
    var close: () -> Void
    @State private var paragraphs: [String] = []

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(document.title).font(.headline)
                Spacer()
                Button("Done", action: close).font(.headline)
            }
            .lineLimit(1)
            .padding(16)
            .chrome()
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(paragraphs.indices, id: \.self) { i in
                        paragraph(paragraphs[i])
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(20)
            }
        }
        .background(Color(uiColor: .systemBackground))
        .task { paragraphs = Self.load(document) }
    }

    @ViewBuilder private func paragraph(_ text: String) -> some View {
        if text.hasPrefix("=== ") {
            Text(text.trimmingCharacters(in: CharacterSet(charactersIn: "= ")))
                .font(.headline)
                .padding(.top, 10)
                .chrome()
        } else if document == .licences {
            Text(text).font(.footnote).chrome()
        } else {
            Text(text)
        }
    }

    /// Blank lines separate paragraphs. Licence files are hard-wrapped at 80
    /// columns, so single line breaks become spaces and the text fits the phone.
    private static func load(_ document: HearDocument) -> [String] {
        guard let url = Bundle.main.url(forResource: document.rawValue, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return [] }
        return text
            .components(separatedBy: "\n\n")
            .map { $0.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
