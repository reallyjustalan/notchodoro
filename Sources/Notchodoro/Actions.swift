import AppKit

/// One thing you can do from the current state. Shared by the notch tab and the menu.
struct SessionAction {
    let tabTitle: String   // for the tab's buttons, e.g. "Focus 25m"
    let shortTitle: String // fallback when space is tight, e.g. "Focus"
    let menuTitle: String  // descriptive, for the dropdown menu
    let primary: Bool      // the natural next step
    let needsConfirm: Bool // ends something early -> requires a second click
    let tint: NSColor
    let run: @MainActor () -> Void
}

@MainActor
extension PomodoroEngine {
    var actions: [SessionAction] {
        let s = Settings.shared
        let e = self

        func start(_ p: Phase, primary: Bool, early: Bool = false) -> SessionAction {
            let m = s.minutes(for: p)
            let short: String
            switch p {
            case .work: short = "Focus"
            case .shortBreak: short = "Break"
            case .longBreak: short = "Long"
            case .idle: short = ""
            }
            return SessionAction(
                tabTitle: early ? "\(short) now" : "\(short) \(m)m",
                shortTitle: short,
                menuTitle: early ? "End Early & Start \(p.title) (\(m) min)" : "Start \(p.title) (\(m) min)",
                primary: primary,
                needsConfirm: early,
                tint: p.color,
                run: { e.start(p) })
        }

        func stop(early: Bool) -> SessionAction {
            SessionAction(
                tabTitle: "Stop",
                shortTitle: "Stop",
                menuTitle: early ? "Stop Early (go idle)" : "Stop (go idle)",
                primary: false,
                needsConfirm: early,
                tint: .gray,
                run: { e.stop() })
        }

        switch (phase, isOvertime) {
        case (.idle, _):
            return [start(.work, primary: true), start(.shortBreak, primary: false), start(.longBreak, primary: false)]
        case (.work, true):
            let b = suggestedBreak
            return [start(b, primary: true), start(b == .longBreak ? .shortBreak : .longBreak, primary: false), stop(early: false)]
        case (.work, false):
            return [start(suggestedBreak, primary: false, early: true), stop(early: true)]
        case (_, true):
            return [start(.work, primary: true), stop(early: false)]
        case (_, false):
            return [start(.work, primary: false, early: true), stop(early: true)]
        }
    }
}
