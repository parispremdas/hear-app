import Foundation

/// Launch arguments for checking the layout in a test build:
/// `-HearDemo listening|paused|idle|failed` shows sample captions without the
/// microphone or the model; `-HearFlipped YES` turns the UI upside down;
/// `-textSize 0…8` and `-lightMode YES` set the reader's settings.
/// Release builds ignore all of it.
enum Demo {
    static var isOn: Bool {
        #if DEBUG
        UserDefaults.standard.string(forKey: "HearDemo") != nil
        #else
        false
        #endif
    }

    static var state: String { UserDefaults.standard.string(forKey: "HearDemo") ?? "" }
    /// `-HearDemoPanel menu|about|privacy|licences` opens one of the panels.
    static var panel: String { isOn ? UserDefaults.standard.string(forKey: "HearDemoPanel") ?? "" : "" }
}
