import AppKit
import ServiceManagement

/// NSMenuItem that runs a closure.
@MainActor
final class ActionItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(_ title: String, key: String = "", handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { handler() }
}

/// Menu bar icon + dropdown. Every start/stop is an explicit click; stopping early
/// sits behind a confirm submenu so it can't happen by accident.
@MainActor
final class StatusController: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private let engine: PomodoroEngine
    private let log: SessionLog
    private let onSettingsChanged: () -> Void
    private var headerItem: NSMenuItem?
    private var menuOpen = false

    init(engine: PomodoroEngine, log: SessionLog, onSettingsChanged: @escaping () -> Void) {
        self.engine = engine
        self.log = log
        self.onSettingsChanged = onSettingsChanged
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        statusItem.button?.imagePosition = .imageLeading
        refresh()
    }

    // MARK: - Menu bar title

    func refresh() {
        guard let button = statusItem.button else { return }
        if engine.phase == .idle || !Settings.shared.showMenuBarTimer {
            let img = NSImage(systemSymbolName: "timer", accessibilityDescription: "Notchodoro")
            img?.isTemplate = true
            button.image = img
            button.attributedTitle = NSAttributedString(string: "")
        } else {
            button.image = nil
            let s = NSMutableAttributedString(string: "● ", attributes: [
                .foregroundColor: engine.phase.displayColor(progress: engine.progress, overtime: engine.isOvertime),
                .font: NSFont.systemFont(ofSize: 10),
                .baselineOffset: 1,
            ])
            s.append(NSAttributedString(string: clockText(), attributes: [
                .foregroundColor: NSColor.labelColor,
                .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular),
            ]))
            button.attributedTitle = s
        }
        if menuOpen { headerItem?.attributedTitle = headerTitle() }
    }

    private func clockText() -> String {
        engine.isOvertime ? "+" + Self.clock(engine.overtime) : Self.clock(engine.remaining.rounded(.up))
    }

    private func headerTitle() -> NSAttributedString {
        let text: String
        switch engine.phase {
        case .idle:
            text = ""
        default:
            text = engine.isOvertime
                ? "\(engine.phase.title) · done, +\(Self.clock(engine.overtime)) overtime"
                : "\(engine.phase.title) · \(Self.clock(engine.remaining.rounded(.up))) left"
        }
        return NSAttributedString(string: text, attributes: [.font: NSFont.menuFont(ofSize: 0).bold])
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) { rebuild() }
    func menuWillOpen(_ menu: NSMenu) { menuOpen = true }
    func menuDidClose(_ menu: NSMenu) { menuOpen = false }

    private func rebuild() {
        menu.removeAllItems()

        if engine.phase != .idle { // idle is self-evident; no header needed
            let header = NSMenuItem()
            header.attributedTitle = headerTitle()
            menu.addItem(header)
            headerItem = header
        } else {
            headerItem = nil
        }
        menu.addItem(info(cycleText()))
        menu.addItem(.separator())

        addActions()

        menu.addItem(.separator())
        let st = log.todayStats()
        let n = st.focusSessions
        menu.addItem(info("Today: \(n) focus session\(n == 1 ? "" : "s") · \(Self.duration(st.focusSeconds)) focused"))
        menu.addItem(ActionItem("Open Log") { [log] in NSWorkspace.shared.open(log.url) })
        menu.addItem(ActionItem("Show Log in Finder") { [log] in
            NSWorkspace.shared.activateFileViewerSelecting([log.url])
        })
        menu.addItem(.separator())
        menu.addItem(settingsItem())
        menu.addItem(.separator())
        menu.addItem(ActionItem("Quit Notchodoro", key: "q") { NSApp.terminate(nil) })
    }

    private func addActions() {
        for a in engine.actions {
            let title = (a.primary ? "▶ " : "") + a.menuTitle
            if a.needsConfirm {
                menu.addItem(confirmMenu(title + "…", [("Confirm", a.run)]))
            } else {
                menu.addItem(ActionItem(title, handler: a.run))
            }
        }
    }

    /// Opens the same menu anchored under a view (used by the notch tab's ⋯ button).
    func popUp(from view: NSView) {
        rebuild()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -6), in: view)
    }

    private func settingsItem() -> NSMenuItem {
        let s = Settings.shared
        let changed = onSettingsChanged
        let sub = NSMenu()
        sub.autoenablesItems = false

        sub.addItem(choiceMenu("Focus length", [15, 20, 25, 30, 45, 50, 60, 90], s.workMinutes, " min") { s.workMinutes = $0 })
        sub.addItem(choiceMenu("Short break", [3, 5, 10, 15], s.shortBreakMinutes, " min") { s.shortBreakMinutes = $0 })
        sub.addItem(choiceMenu("Long break", [10, 15, 20, 30], s.longBreakMinutes, " min") { s.longBreakMinutes = $0 })
        sub.addItem(choiceMenu("Long break every", [2, 3, 4, 5, 6], s.longBreakEvery, " sessions") { s.longBreakEvery = $0 })
        sub.addItem(.separator())

        // Sound
        let soundParent = NSMenuItem(title: "Sound: \(s.sound.title)", action: nil, keyEquivalent: "")
        let soundMenu = NSMenu()
        soundMenu.autoenablesItems = false
        for level in SoundLevel.allCases {
            let i = ActionItem(level.title) { s.sound = level; changed() }
            i.state = s.sound == level ? .on : .off
            soundMenu.addItem(i)
        }
        soundMenu.addItem(.separator())
        soundMenu.addItem(ActionItem("Test Sound") { Sound.play(for: .work, level: s.sound == .off ? .soft : s.sound) })
        soundParent.submenu = soundMenu
        sub.addItem(soundParent)

        // Ring
        let widths: [(String, Double)] = [("Thin", 2.0), ("Medium", 4.0), ("Thick", 6.0), ("Chunky", 8.0)]
        let ringParent = NSMenuItem(title: "Ring thickness", action: nil, keyEquivalent: "")
        let ringMenu = NSMenu()
        ringMenu.autoenablesItems = false
        for (name, w) in widths {
            let i = ActionItem(name) { s.ringWidth = w; changed() }
            i.state = abs(s.ringWidth - w) < 0.01 ? .on : .off
            ringMenu.addItem(i)
        }
        ringParent.submenu = ringMenu
        sub.addItem(ringParent)

        let glows: [(String, Double)] = [("Off", 0), ("Subtle", 4), ("Bright", 8), ("Max", 14)]
        let glowParent = NSMenuItem(title: "Glow", action: nil, keyEquivalent: "")
        let glowMenu = NSMenu()
        glowMenu.autoenablesItems = false
        for (name, g) in glows {
            let i = ActionItem(name) { s.ringGlow = g; changed() }
            i.state = abs(s.ringGlow - g) < 0.01 ? .on : .off
            glowMenu.addItem(i)
        }
        glowParent.submenu = glowMenu
        sub.addItem(glowParent)

        let idle = ActionItem("Show ring when idle") { s.showRingWhenIdle.toggle(); changed() }
        idle.state = s.showRingWhenIdle ? .on : .off
        sub.addItem(idle)

        let tab = ActionItem("Open tab when hovering the notch") { s.notchTabOnHover.toggle(); changed() }
        tab.state = s.notchTabOnHover ? .on : .off
        sub.addItem(tab)

        let bgParent = NSMenuItem(title: "Tab background", action: nil, keyEquivalent: "")
        let bgMenu = NSMenu()
        bgMenu.autoenablesItems = false
        for (name, key) in [("Clear glass", "clear"), ("Glass", "glass"), ("Frosted", "frosted")] {
            let i = ActionItem(name) { s.tabBackground = key; changed() }
            i.state = s.tabBackground == key ? .on : .off
            bgMenu.addItem(i)
        }
        bgParent.submenu = bgMenu
        sub.addItem(bgParent)

        let timer = ActionItem("Show countdown in menu bar") { s.showMenuBarTimer.toggle(); changed() }
        timer.state = s.showMenuBarTimer ? .on : .off
        sub.addItem(timer)
        sub.addItem(.separator())

        let login = ActionItem("Launch at Login") { [weak self] in self?.toggleLaunchAtLogin() }
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        sub.addItem(login)

        let parent = NSMenuItem(title: "Settings", action: nil, keyEquivalent: "")
        parent.submenu = sub
        return parent
    }

    // MARK: - Helpers

    private func info(_ text: String) -> NSMenuItem {
        let i = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
    }

    private func cycleText() -> String {
        let every = Settings.shared.longBreakEvery
        let done = min(engine.completedInCycle, every)
        let dots = String(repeating: "●", count: done) + String(repeating: "○", count: every - done)
        return "Cycle \(dots)  (long break after \(every))"
    }

    private func confirmMenu(_ title: String, _ options: [(String, @MainActor () -> Void)]) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false
        for (t, h) in options { sub.addItem(ActionItem(t, handler: h)) }
        parent.submenu = sub
        return parent
    }

    private func choiceMenu(_ title: String, _ options: [Int], _ current: Int, _ suffix: String,
                            set: @escaping @MainActor (Int) -> Void) -> NSMenuItem {
        let changed = onSettingsChanged
        let parent = NSMenuItem(title: "\(title): \(current)\(suffix)", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false
        for o in options {
            let i = ActionItem("\(o)\(suffix)") { set(o); changed() }
            i.state = o == current ? .on : .off
            sub.addItem(i)
        }
        parent.submenu = sub
        return parent
    }

    private func toggleLaunchAtLogin() {
        let svc = SMAppService.mainApp
        do {
            if svc.status == .enabled {
                try svc.unregister()
            } else {
                try svc.register()
                if svc.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Couldn't change Launch at Login"
            alert.informativeText = "\(error.localizedDescription)\n\nTip: move Notchodoro.app into /Applications first."
            alert.runModal()
        }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let t = max(0, Int(seconds))
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    static func duration(_ seconds: Double) -> String {
        let mins = Int(seconds / 60)
        return mins >= 60 ? "\(mins / 60)h \(mins % 60)m" : "\(mins)m"
    }
}

private extension NSFont {
    var bold: NSFont { NSFontManager.shared.convert(self, toHaveTrait: .boldFontMask) }
}
