import SwiftUI

@main
@MainActor
struct HearApp: App {
    @State private var engine: SpeechEngine
    @State private var captioner: Captioner
    @State private var flip = FlipDetector()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let engine = SpeechEngine()
        _engine = State(initialValue: engine)
        _captioner = State(initialValue: Captioner(engine: engine))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(engine)
                .environment(captioner)
                // Monochrome controls.
                .tint(.primary)
                .appTextSize()
                .appAppearance()
                .flipsWithPhone(flip.isFlipped)
                .task {
                    #if DEBUG
                    if Demo.isOn { return captioner.showDemo() }
                    #endif
                    if engine.isInstalled { await engine.prepare() }
                }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    switch phase {
                    case .active:
                        captioner.appIsActive = true
                        flip.start()
                        Task { await captioner.resumeAfterSystem() }
                    case .background:
                        // Captions nobody can see are pointless, and the
                        // microphone shouldn't run unseen. Back on screen, it picks up again.
                        captioner.appIsActive = false
                        captioner.pauseForSystem()
                        flip.stop()
                    default:
                        break
                    }
                }
        }
    }
}

@MainActor
struct RootView: View {
    @Environment(SpeechEngine.self) private var engine

    var body: some View {
        if engine.isInstalled {
            ListenView()
        } else {
            SetupView()
        }
    }
}
