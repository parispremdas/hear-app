import SwiftUI

/// Monochrome, sans-serif throughout. State is carried by shape, weight and
/// value, never by colour alone: the reader's phone may be in greyscale.
enum Theme {
    /// Live captions: the system sans-serif, a size up from body text.
    static let caption = Font.system(.title2).weight(.medium)
}

/// Hear sets its own text size and ignores the iPhone's (Larger Text and
/// Bold Text), so it opens the same on every phone and is changed in one
/// place: A− / A+. It starts three steps above the iPhone's default, because
/// it is for an older reader.
///
/// Only reading text follows this size. Buttons, the header and the menu are
/// chrome, drawn at one fixed size (`chrome()`) that fits the narrowest iPhone.
enum TextSize {
    static let key = "textSize"
    static let steps: [DynamicTypeSize] = [
        .large, .xLarge, .xxLarge, .xxxLarge,
        .accessibility1, .accessibility2, .accessibility3, .accessibility4, .accessibility5,
    ]
    static let standard = 3  // .xxxLarge: body 23 pt, captions 28 pt

    static func size(at step: Int) -> DynamicTypeSize {
        steps[min(max(step, 0), steps.count - 1)]
    }
}

private struct AppTextSize: ViewModifier {
    @AppStorage(TextSize.key) private var step = TextSize.standard

    func body(content: Content) -> some View {
        content
            // Replaces the phone's Larger Text setting rather than adding to it.
            .dynamicTypeSize(TextSize.size(at: step))
            // And its Bold Text setting.
            .environment(\.legibilityWeight, .regular)
    }
}

extension View {
    func appTextSize() -> some View { modifier(AppTextSize()) }
    func appAppearance() -> some View { modifier(AppAppearance()) }

    /// One fixed size for controls, whatever the reading size. Everything
    /// drawn with it is laid out to fit a 320-point-wide screen (an iPhone SE
    /// or a mini with Display Zoom), the narrowest an iPhone gets.
    func chrome() -> some View { dynamicTypeSize(.xLarge) }
}

/// A 44-point square key — the size Apple gives as the smallest comfortable
/// touch target. It never grows with text, so the header always fits.
struct KeyButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 44, height: 44)
            .background(Color.primary.opacity(configuration.isPressed ? 0.22 : 0.1),
                        in: RoundedRectangle(cornerRadius: 10))
            .opacity(isEnabled ? 1 : 0.35)
            .contentShape(Rectangle())
    }
}

/// Dark (white on black) unless the reader switches to light (black on
/// white) in the menu. Everything is drawn in semantic colours, so the one
/// setting turns the whole app.
enum Appearance {
    static let lightKey = "lightMode"
}

private struct AppAppearance: ViewModifier {
    @AppStorage(Appearance.lightKey) private var light = false

    func body(content: Content) -> some View {
        content.preferredColorScheme(light ? .light : .dark)
    }
}

@MainActor
struct AppearanceSwitch: View {
    @AppStorage(Appearance.lightKey) private var light = false

    var body: some View {
        Toggle(isOn: $light) {
            Label("Light mode", systemImage: light ? "sun.max.fill" : "sun.max")
        }
    }
}

/// A− / A+ for the whole app. The glyphs are fixed sizes so the two keys
/// always read as small and large, whatever the text size.
@MainActor
struct TextSizeButtons: View {
    @AppStorage(TextSize.key) private var step = TextSize.standard

    var body: some View {
        HStack(spacing: 6) {
            Button { step = max(step - 1, 0) } label: {
                Text("A").font(.system(size: 15, weight: .semibold))
            }
            .disabled(step <= 0)
            .accessibilityLabel("Smaller text")
            Button { step = min(step + 1, TextSize.steps.count - 1) } label: {
                Text("A").font(.system(size: 25, weight: .semibold))
            }
            .disabled(step >= TextSize.steps.count - 1)
            .accessibilityLabel("Larger text")
        }
        .buttonStyle(KeyButtonStyle())
    }
}
