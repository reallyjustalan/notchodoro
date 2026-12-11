import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var log: SessionLog!
    private var engine: PomodoroEngine!
    private var overlay: NotchOverlay!
    private var status: StatusController!
    private var tab: NotchTab!

    func applicationDidFinishLaunching(_ notification: Notification) {
        log = SessionLog()
        engine = PomodoroEngine(log: log)
        overlay = NotchOverlay()
        status = StatusController(engine: engine, log: log) { [weak self] in
            self?.overlay.layout()
            self?.tab.layout()
            self?.refresh()
        }
        tab = NotchTab(engine: engine, log: log) { [weak self] view in
            self?.status.popUp(from: view)
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.tab.layout() }
        }

        engine.onTick = { [weak self] in self?.refresh() }
        engine.onPlannedTimeReached = { phase in
            Sound.play(for: phase, level: Settings.shared.sound)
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

    private func refresh() {
        overlay.update(phase: engine.phase, startedAt: engine.startedAt, planned: engine.planned,
                       overtime: engine.isOvertime ? engine.overtime : nil)
        status.refresh()
        tab.refresh()
    }
}
