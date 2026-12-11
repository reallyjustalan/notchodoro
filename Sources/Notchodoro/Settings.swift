import Foundation

enum SoundLevel: String, CaseIterable {
    case off, soft, loud

    var title: String {
        switch self {
        case .off: return "Muted"
        case .soft: return "Soft"
        case .loud: return "Loud"
        }
    }
}

/// Thin wrapper over UserDefaults. Everything persists between launches.
@MainActor
final class Settings {
    static let shared = Settings()
    private let d = UserDefaults.standard

    private init() {
        d.register(defaults: [
            "workMinutes": 25,
            "shortBreakMinutes": 5,
            "longBreakMinutes": 15,
            "longBreakEvery": 4,
            "sound": SoundLevel.soft.rawValue,
            "ringWidth": 4.0,
            "ringGlow": 8.0,
            "showRingWhenIdle": true,
            "showMenuBarTimer": false,
            "notchTabOnHover": true,
            "tabBackground": "clear", // clear | glass | frosted
            // Fine-tuning (set via `defaults write`, see README)
            "ringGap": 0.0,       // shift the line outward (pt)
            "ringOverfill": 8.0,  // how far the stroke extends hidden under the notch (pt)
            "notchCornerRadius": 8.0,
            "secondsPerMinute": 60.0,
        ])
    }

    var workMinutes: Int {
        get { d.integer(forKey: "workMinutes") }
        set { d.set(newValue, forKey: "workMinutes") }
    }
    var shortBreakMinutes: Int {
        get { d.integer(forKey: "shortBreakMinutes") }
        set { d.set(newValue, forKey: "shortBreakMinutes") }
    }
    var longBreakMinutes: Int {
        get { d.integer(forKey: "longBreakMinutes") }
        set { d.set(newValue, forKey: "longBreakMinutes") }
    }
    var longBreakEvery: Int {
        get { max(1, d.integer(forKey: "longBreakEvery")) }
        set { d.set(newValue, forKey: "longBreakEvery") }
    }
    var sound: SoundLevel {
        get { SoundLevel(rawValue: d.string(forKey: "sound") ?? "") ?? .soft }
        set { d.set(newValue.rawValue, forKey: "sound") }
    }
    var ringWidth: Double {
        get { d.double(forKey: "ringWidth") }
        set { d.set(newValue, forKey: "ringWidth") }
    }
    var ringGlow: Double {
        get { d.double(forKey: "ringGlow") }
        set { d.set(newValue, forKey: "ringGlow") }
    }
    var showRingWhenIdle: Bool {
        get { d.bool(forKey: "showRingWhenIdle") }
        set { d.set(newValue, forKey: "showRingWhenIdle") }
    }
    var showMenuBarTimer: Bool {
        get { d.bool(forKey: "showMenuBarTimer") }
        set { d.set(newValue, forKey: "showMenuBarTimer") }
    }
    var notchTabOnHover: Bool {
        get { d.bool(forKey: "notchTabOnHover") }
        set { d.set(newValue, forKey: "notchTabOnHover") }
    }
    var tabBackground: String {
        get { d.string(forKey: "tabBackground") ?? "clear" }
        set { d.set(newValue, forKey: "tabBackground") }
    }
    var ringGap: Double { d.double(forKey: "ringGap") }
    var ringOverfill: Double { max(0, d.double(forKey: "ringOverfill")) }
    var notchCornerRadius: Double { d.double(forKey: "notchCornerRadius") }
    var secondsPerMinute: Double { max(1, d.double(forKey: "secondsPerMinute")) }
    /// Testing mode: sped-up minutes. Sessions aren't logged while it's on.
    var isTestingMode: Bool { secondsPerMinute != 60 }

    func minutes(for phase: Phase) -> Int {
        switch phase {
        case .idle: return 0
        case .work: return workMinutes
        case .shortBreak: return shortBreakMinutes
        case .longBreak: return longBreakMinutes
        }
    }
}
