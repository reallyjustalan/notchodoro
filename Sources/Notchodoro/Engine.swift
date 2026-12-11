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

    // Colours come from the selected theme.
    @MainActor var color: NSColor { Settings.shared.theme.color(self) }

    /// Ring colour while filling: starts at the phase colour and shifts to the theme's "done" colour.
    @MainActor func progressColor(_ progress: Double) -> NSColor { Settings.shared.theme.progressColor(self, progress) }

    /// Colour once the planned time has passed (focus → theme's overtime colour; breaks stay "done").
    @MainActor var overtimeColor: NSColor { Settings.shared.theme.overtimeColor(self) }

    /// Colour for the current state: progress colour, or the overtime colour once past time.
    @MainActor func displayColor(progress: Double, overtime: Bool) -> NSColor {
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
    /// Name of the timer preset the current session was started with (logged).
    private(set) var presetName = ""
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
            presetName = Settings.shared.timer.name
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
        log.append(phase: phase, start: startedAt, end: end, planned: planned, actual: actual,
                   outcome: outcome, timerPreset: presetName)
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
