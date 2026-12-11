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

/// Where the progress line is drawn.
enum RingShape: String, CaseIterable {
    case notch    // around the notch (a notch is drawn on displays without one)
    case topEdge  // a straight line along the top of the screen
    var title: String { self == .notch ? "Around the notch" : "Along the top edge" }
}

/// Thin wrapper over UserDefaults. Everything persists between launches.
@MainActor
final class Settings {
    static let shared = Settings()
    private let d = UserDefaults.standard

    private init() {
        d.register(defaults: [
            "sound": SoundLevel.soft.rawValue,
            "showRingWhenIdle": true,
            "showMenuBarTimer": false,
            "notchTabOnHover": true,
            "ringShape": RingShape.notch.rawValue,
            // Fine-tuning (set via `defaults write`, see README)
            "ringGap": 0.0,       // shift the line outward (pt)
            "ringOverfill": 8.0,  // how far the stroke extends hidden under the notch (pt)
            "notchCornerRadius": 8.0,
            "secondsPerMinute": 60.0,
        ])
    }

    // Timing comes from the selected timer preset, looks from the selected theme (see Profiles.swift).
    var timer: TimerPreset { Profiles.shared.timer }
    var theme: Theme { Profiles.shared.theme }
    var workMinutes: Int { timer.focus }
    var shortBreakMinutes: Int { timer.shortBreak }
    var longBreakMinutes: Int { timer.longBreak }
    var longBreakEvery: Int { max(1, timer.longBreakEvery) }
    var ringWidth: Double { theme.ringWidth }
    var ringGlow: Double { theme.glow }
    var tabBackground: String { theme.tabBackground }

    var sound: SoundLevel {
        get { SoundLevel(rawValue: d.string(forKey: "sound") ?? "") ?? .soft }
        set { d.set(newValue.rawValue, forKey: "sound") }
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
    var ringShape: RingShape {
        get { RingShape(rawValue: d.string(forKey: "ringShape") ?? "") ?? .notch }
        set { d.set(newValue.rawValue, forKey: "ringShape") }
    }
    /// Dev: behave as if no display has a notch (`defaults write com.alan.notchodoro simulateNoNotch -bool true`).
    var simulateNoNotch: Bool { d.bool(forKey: "simulateNoNotch") }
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
