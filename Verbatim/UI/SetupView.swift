import SwiftUI
import UIKit

/// First launch only: fetch the model once, then everything is offline.
@MainActor
struct SetupView: View {
    @Environment(SpeechEngine.self) private var engine

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Spacer()
            Text("Hear")
                .font(.largeTitle.weight(.semibold))
            Text("Live captions of what people say, on this iPhone. Nothing is recorded or saved, and nothing leaves the phone.")
                .font(.title3)
            Text("It needs its speech model first: a one-time download of about \(SpeechEngine.downloadSize). Wi-Fi recommended.")
                .foregroundStyle(.secondary)
            Spacer()
            action
            Text("Uses NVIDIA's Parakeet speech model, running on the iPhone's Neural Engine via FluidAudio.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(24)
        // A phone that auto-locks mid-download stalls it, so stay awake until
        // the model is in. The listening screen takes over from there.
        .onChange(of: engine.phase, initial: true) { _, phase in
            switch phase {
            case .downloading, .loading: UIApplication.shared.isIdleTimerDisabled = true
            default: UIApplication.shared.isIdleTimerDisabled = false
            }
        }
    }

    @ViewBuilder private var action: some View {
        switch engine.phase {
        case .downloading(let fraction, _) where fraction >= 0.995:
            // The download is done; the first compile for the Neural Engine isn't.
            ProgressView("Almost ready. The first time can take a minute or two.")
        case .downloading(let fraction, let detail):
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: fraction)
                HStack {
                    Text(detail)
                    Spacer()
                    Text(fraction, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        case .loading:
            ProgressView("Almost ready. The first time can take a minute or two.")
        case .failed(let message):
            VStack(alignment: .leading, spacing: 12) {
                Text(message).font(.subheadline)
                download("Try again")
            }
        case .notInstalled, .ready:
            download("Download model")
        }
    }

    private func download(_ title: String) -> some View {
        Button {
            Task { await engine.prepare() }
        } label: {
            Text(title).frame(maxWidth: .infinity).padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .foregroundStyle(Color(uiColor: .systemBackground))
    }
}
