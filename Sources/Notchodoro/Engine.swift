import AppKit

enum Phase: String {
    case idle
    case work
    case shortBreak = "short_break"
    case longBreak = "long_break"

    var title: String {
        switch self {
        case .idle: return "Idle"
        case .work: return "Focus"
        case .shortBreak: return "Short Break"
        case .longBreak: return "Long Break"
        }
    }

    var isBreak: Bool { self == .shortBreak || self == .longBreak }

    var color: NSColor {
        switch self {
        case .idle: return NSColor(white: 0.62, alpha: 1)
        case .work: return NSColor(srgbRed: 1.00, green: 0.33, blue: 0.25, alpha: 1) // tomato
        case .shortBreak: return NSColor(hue: startHue, saturation: 0.78, brightness: 1, alpha: 1) // sky blue
        case .longBreak: return NSColor(hue: startHue, saturation: 0.72, brightness: 1, alpha: 1) // indigo
        }
    }

    private var startHue: CGFloat {
        switch self {
        case .idle, .work: return 0.0   // red
        case .shortBreak: return 0.55    // sky blue
        case .longBreak: return 0.68     // indigo
        }
    }

    /// Progress-bar colour: starts at the phase colour and shifts to green as the loop fills.
    /// Focus: red → orange → yellow → green. Breaks: blue → teal → green.
    func progressColor(_ progress: Double) -> NSColor {
        guard self != .idle else { return color }
        let t = CGFloat(min(max(progress, 0), 1))
        let green: CGFloat = 0.36
        let hue = startHue + (green - startHue) * t
        return NSColor(hue: hue, saturation: 0.8, brightness: 1, alpha: 1)
    }

    /// Colour once the planned time has passed. Focus overtime turns a steady purple
    /// (a gentle "you're past time" cue, no flashing); breaks stay at full green.
    var overtimeColor: NSColor {
        switch self {
        case .work: return NSColor(hue: 0.80, saturation: 0.7, brightness: 1, alpha: 1) // purple
        default: return progressColor(1)
        }
    }

    /// Colour for the current state: progress colour, or the overtime colour once past time.
    func displayColor(progress: Double, overtime: Bool) -> NSColor {
        overtime ? overtimeColor : progressColor(progress)
    }
}

/// The timer state machine. Nothing transitions on its own: when the planned time
/// is reached it keeps counting overtime until you confirm the next step.
@MainActor
final class PomodoroEngine {
    private(set) var phase: Phase = .idle
    private(set) var startedAt = Date()
    private(set) var planned: TimeInterval = 0
    /// Completed focus sessions since the last long break.
    private(set) var completedInCycle = 0

    var onTick: (() -> Void)?
    var onPlannedTimeReached: ((Phase) -> Void)?

    private let log: SessionLog
    private var timer: Timer?
    private var endAnnounced = false
    private var activity: NSObjectProtocol?

    init(log: SessionLog) { self.log = log }

    var isRunning: Bool { phase != .idle }
    var elapsed: TimeInterval { isRunning ? Date().timeIntervalSince(startedAt) : 0 }
    var remaining: TimeInterval { planned - elapsed }
    var isOvertime: Bool { isRunning && elapsed >= planned }
    var overtime: TimeInterval { max(0, elapsed - planned) }
    var progress: Double {
        guard isRunning, planned > 0 else { return 0 }
        return min(1, elapsed / planned)
    }

    /// Which break you'd get if you finished the current focus session now.
    var suggestedBreak: Phase {
        let done = completedInCycle + ((phase == .work && isOvertime) ? 1 : 0)
        return done >= Settings.shared.longBreakEvery ? .longBreak : .shortBreak
    }

    func start(_ next: Phase) {
        closeCurrent(outcome: nil)
        phase = next
        if next == .longBreak { completedInCycle = 0 }

        if next == .idle {
            stopTimer()
        } else {
            startedAt = Date()
            planned = Double(Settings.shared.minutes(for: next)) * Settings.shared.secondsPerMinute
            endAnnounced = false
            startTimer()
        }
        onTick?()
    }

    func stop() { start(.idle) }

    func shutdown() {
        closeCurrent(outcome: "app_quit")
        phase = .idle
        stopTimer()
    }

    private func closeCurrent(outcome forced: String?) {
        guard isRunning else { return }
        let end = Date()
        let actual = end.timeIntervalSince(startedAt)
        let completed = actual >= planned
        let outcome = forced ?? (completed ? "completed" : "stopped_early")
        log.append(phase: phase, start: startedAt, end: end, planned: planned, actual: actual, outcome: outcome)
        if phase == .work && completed { completedInCycle += 1 }
    }

    private func startTimer() {
        if activity == nil {
            // Keep App Nap from delaying the ring; does not prevent system sleep.
            activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Pomodoro running")
        }
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common) // keeps ticking while the menu is open
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
        if let a = activity { ProcessInfo.processInfo.endActivity(a) }
        activity = nil
    }

    private func tick() {
        if isOvertime && !endAnnounced {
            endAnnounced = true
            onPlannedTimeReached?(phase)
        }
        onTick?()
    }
}
