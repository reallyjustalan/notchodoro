import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var log: SessionLog!
    private var engine: PomodoroEngine!
    private var overlay: NotchOverlay!
    private var status: StatusController!
    private var tab: NotchTab!
    private var glow: ScreenGlow!
    private var settingsWindow: SettingsWindowController!
    private var settingsApplyQueued = false
    private var lastSession = ""

    func applicationDidFinishLaunching(_ notification: Notification) {
        log = SessionLog()
        engine = PomodoroEngine(log: log)
        _ = Profiles.shared // load / migrate profiles before anything reads settings
        overlay = NotchOverlay()
        glow = ScreenGlow()
        settingsWindow = SettingsWindowController(log: log) { [weak self] theme in
            self?.glow.preview(theme.overtimeColor(.work), style: theme.alert)
        }
        status = StatusController(engine: engine, log: log) { [weak self] pane in
            self?.settingsWindow.show(pane)
        }
        tab = NotchTab(engine: engine, log: log) { [weak self] view in
            self?.status.popUp(from: view)
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.tab.layout() }
        }
        // Any settings change (menu, Settings window) → re-apply looks. Coalesced to once per runloop turn.
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsChanged() }
        }

        engine.onTick = { [weak self] in self?.refresh() }
        engine.onPlannedTimeReached = { [weak self] phase in
            Sound.play(for: phase, level: Settings.shared.sound)
            let theme = Settings.shared.theme
            if theme.alert == .standard { self?.glow.flash(theme.overtimeColor(phase)) }
            // .maximal is handled in refresh() (steady glow for the whole overtime).
        }

        // Hidden helper for testing: `open Notchodoro.app --args --start work|short|long`
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "--start"), i + 1 < args.count {
            switch args[i + 1] {
            case "work": engine.start(.work)
            case "short": engine.start(.shortBreak)
            case "long": engine.start(.longBreak)
            default: break
            }
        }
        // `--settings [timers|themes|general|log]` opens the Settings window (dev/testing).
        if let i = args.firstIndex(of: "--settings") {
            let name = i + 1 < args.count ? args[i + 1] : ""
            settingsWindow.show(SettingsWindowController.Pane.allCases.first { "\($0)" == name })
        }

        refresh()

        // Dev: `--snapshot-tab <dir>` renders the tab in a few states (light + dark) and quits.
        if let i = args.firstIndex(of: "--snapshot-tab"), i + 1 < args.count {
            let dir = URL(fileURLWithPath: args[i + 1])
            log.muted = true // don't pollute the real log
            let looks: [(String, NSAppearance?)] = [("light", NSAppearance(named: .aqua)), ("dark", NSAppearance(named: .darkAqua))]
            let states: [(String, () -> Void)] = [
                ("idle", { self.engine.stop() }),
                ("focus", { self.engine.start(.work) }),
                ("break", { self.engine.start(.shortBreak) }),
            ]
            for (state, enter) in states {
                enter()
                for (look, appearance) in looks {
                    tab.snapshot(to: dir.appendingPathComponent("tab-\(state)-\(look).png"), appearance: appearance)
                }
            }
            engine.stop()
            NSApp.terminate(nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine.shutdown()
    }

    private func settingsChanged() {
        guard !settingsApplyQueued else { return }
        settingsApplyQueued = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.settingsApplyQueued = false
                self.overlay.layout()
                self.tab.layout()
                self.refresh()
            }
        }
    }

    private func refresh() {
        overlay.update(phase: engine.phase, startedAt: engine.startedAt, planned: engine.planned,
                       overtime: engine.isOvertime ? engine.overtime : nil)
        status.refresh()
        tab.refresh()

        // Starting/stopping a session clears any glow from the previous one.
        let session = "\(engine.phase.rawValue)|\(engine.startedAt.timeIntervalSince1970)"
        if session != lastSession {
            lastSession = session
            glow.off()
        }
        // Maximal alert: the screen edges stay softly lit for the whole overtime.
        if engine.isOvertime && Settings.shared.theme.alert == .maximal {
            glow.hold(engine.phase.overtimeColor)
        } else if glow.isHolding {
            glow.off() // theme switched away from maximal mid-overtime
        }
    }
}
