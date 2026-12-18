import CoreMotion
import Observation
import SwiftUI

/// Watches gravity to tell when the phone is held upside down. iOS won't
/// rotate an iPhone app upside down (Face ID iPhones don't support it), and
/// rotation lock would stop it anyway, so the app turns itself.
@MainActor
@Observable
final class FlipDetector {
    private(set) var state = FlipState()
    var isFlipped: Bool { state.isFlipped }

    @ObservationIgnored private let motion = CMMotionManager()

    init() {
        // Launch argument `-HearFlipped YES` forces it, for checking the layout.
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "HearFlipped") { state.update(gravityY: 1) }
        #endif
    }

    /// Five readings a second is plenty for this, and costs next to nothing.
    func start() {
        guard !Demo.isOn, motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 0.2
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let y = data?.gravity.y else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                var next = self.state
                next.update(gravityY: y)
                // Only assign on a change, or every reading would redraw the app.
                if next != self.state { self.state = next }
            }
        }
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
    }
}

extension View {
    /// Turns the whole UI 180° about its centre. The safe area is symmetric
    /// under that turn — the notch and home-indicator margins swap ends but the
    /// content stays clear of both — so nothing else needs adjusting. The status
    /// bar would sit upside down at the reader's end, so it's hidden.
    func flipsWithPhone(_ flipped: Bool) -> some View {
        rotationEffect(.degrees(flipped ? 180 : 0))
            .animation(.easeInOut(duration: 0.35), value: flipped)
            .statusBarHidden(flipped)
    }
}
