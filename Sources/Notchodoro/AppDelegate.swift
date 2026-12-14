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
        settingsWindow = SettingsWindowController(log: log) { [weak self] change in
            self?.previewTheme(change)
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

        UpdateChecker.shared.start()

        engine.onTick = { [weak self] in self?.refresh() }
        engine.onPlannedTimeReached = { [weak self] phase in
            let theme = Settings.shared.theme
            let alert = theme.alert(for: phase)
            Sound.play(name: alert.soundName, for: phase, level: Self.soundLevel(alert), repeat: alert.soundRepeat)
            if alert.edges == .brief { self?.glow.brief(GlowLook(theme: theme, phase: phase), alert) }
            // steady / pulse last the whole overtime: handled in refresh().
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

        // Dev: `--preview-alert work|break` plays the active theme's alert preview (same as ▶ in Settings).
        if let i = args.firstIndex(of: "--preview-alert"), i + 1 < args.count {
            let phase: Phase = args[i + 1] == "break" ? .shortBreak : .work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                MainActor.assumeIsolated { self?.previewTheme(.alert(phase)) }
            }
        }

        // Dev: `--export-themes <dir>` writes the built-in themes as .notchodoro-theme files and quits.
        if let i = args.firstIndex(of: "--export-themes"), i + 1 < args.count {
            let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for t in Theme.builtIns {
                try? t.fileData().write(to: dir.appendingPathComponent("\(t.name).\(Theme.fileExtension)"))
            }
            NSApp.terminate(nil)
        }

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
        Sound.stop(fade: false)
        engine.shutdown()
    }

    /// Double-clicked / dropped `.notchodoro-theme` files.
    func application(_ sender: NSApplication, open urls: [URL]) {
        guard ThemeFiles.importThemes(urls) != nil else { return }
        settingsWindow.show(.themes)
        overlay.preview()
    }

    /// Muted in General silences everything; otherwise the alert's own choice, or General's level.
    private static func soundLevel(_ alert: AlertConfig) -> SoundLevel {
        let general = Settings.shared.sound
        guard general != .off else { return .off }
        switch alert.sound {
        case .general: return general
        case .off: return .off
        case .soft: return .soft
        case .loud: return .loud
        }
    }

    private var alertPreviewWork: DispatchWorkItem?
    private var soundPreviewEnd: DispatchWorkItem?

    /// Live preview while a theme is edited in Settings.
    private func previewTheme(_ change: ThemeChange) {
        let theme = Settings.shared.theme
        switch change {
        case .none:
            break
        case .ring:
            overlay.preview()
        case .edge:
            glow.live(GlowLook(theme: theme, phase: .work))
        case .alert(let phase):
            // Wait until a slider stops moving, then play the whole alert once (ring + edges, same timing).
            alertPreviewWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let theme = Settings.shared.theme
                    let alert = theme.alert(for: phase)
                    let duration = self.glow.preview(GlowLook(theme: theme, phase: phase), alert)
                    self.overlay.previewAlert(phase, duration: duration)
                    // Sound too; audible even when General is muted (you're choosing it), unless this alert's sound is Off.
                    var level = Self.soundLevel(alert)
                    if level == .off && alert.sound != .off { level = .soft }
                    Sound.play(name: alert.soundName, for: phase, level: level, repeat: alert.soundRepeat)
                    self.soundPreviewEnd?.cancel()
                    let end = DispatchWorkItem { MainActor.assumeIsolated { Sound.stop() } }
                    self.soundPreviewEnd = end
                    DispatchQueue.main.asyncAfter(deadline: .now() + max(4, duration + 1.5), execute: end)
                }
            }
            alertPreviewWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        }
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
            Sound.stop() // e.g. a song set to repeat until you act
        }
        // Alerts that last the whole overtime.
        let theme = Settings.shared.theme
        let alert = theme.alert(for: engine.phase)
        if engine.isOvertime && (alert.edges == .steady || alert.edges == .pulse) {
            glow.persist(GlowLook(theme: theme, phase: engine.phase), alert)
        } else if glow.isPersistent {
            glow.off() // e.g. theme switched mid-overtime
        }
    }
}
