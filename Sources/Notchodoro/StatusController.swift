import AppKit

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
    private let openSettings: (SettingsWindowController.Pane?) -> Void
    private var headerItem: NSMenuItem?
    private var menuOpen = false

    init(engine: PomodoroEngine, log: SessionLog, openSettings: @escaping (SettingsWindowController.Pane?) -> Void) {
        self.engine = engine
        self.log = log
        self.openSettings = openSettings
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
        // Icon: a notch with a ring that fills with the session. Only redrawn when the ring visibly moves.
        let progress: CGFloat = engine.phase == .idle ? 0 : engine.isOvertime ? 1 : CGFloat(engine.progress)
        let step = engine.phase == .idle ? -1 : Int((progress * 60).rounded())
        if step != iconStep || button.image == nil {
            iconStep = step
            button.image = Self.menuBarIcon(progress: progress)
        }
        if engine.phase != .idle && Settings.shared.showMenuBarTimer {
            button.attributedTitle = NSAttributedString(string: " " + clockText(), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular),
            ])
        } else if !button.attributedTitle.string.isEmpty {
            button.attributedTitle = NSAttributedString(string: "")
        }
        if menuOpen { headerItem?.attributedTitle = headerTitle() }
    }

    private var iconStep = Int.min

    /// Template image (macOS tints it for light/dark menu bars), matching assets/menubar-icon.svg:
    /// a small notch, and a U-shaped ring around it, filled to `progress` (unfilled part faint).
    static func menuBarIcon(progress: CGFloat) -> NSImage {
        // Glyph is vertically centred in the 18 pt box, like the system icons.
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            // Slightly smaller than the box, around its centre, to match SF Symbols' visual size.
            ctx.translateBy(x: 9, y: 9.25); ctx.scaleBy(x: 0.86, y: 0.86); ctx.translateBy(x: -9, y: -9)
            let ring = CGMutablePath()
            ring.move(to: CGPoint(x: 2.75, y: 3))
            ring.addArc(tangent1End: CGPoint(x: 2.75, y: 15), tangent2End: CGPoint(x: 15.25, y: 15), radius: 4.5)
            ring.addArc(tangent1End: CGPoint(x: 15.25, y: 15), tangent2End: CGPoint(x: 15.25, y: 3), radius: 4.5)
            ring.addLine(to: CGPoint(x: 15.25, y: 3))
            let length: CGFloat = 2 * (12 - 4.5) + .pi * 4.5 + (12.5 - 9) + 1 // + round-cap slack

            ctx.setLineWidth(2)
            ctx.setLineCap(.round)
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.4).cgColor)
            ctx.addPath(ring)
            ctx.strokePath()
            if progress > 0 {
                ctx.setStrokeColor(NSColor.black.cgColor)
                if progress < 1 { ctx.setLineDash(phase: 0, lengths: [max(0.01, progress * length), 60]) }
                ctx.addPath(ring)
                ctx.strokePath()
                ctx.setLineDash(phase: 0, lengths: [])
            }

            let notch = CGMutablePath()
            notch.move(to: CGPoint(x: 5, y: 2))
            notch.addArc(tangent1End: CGPoint(x: 5, y: 12.5), tangent2End: CGPoint(x: 13, y: 12.5), radius: 2.5)
            notch.addArc(tangent1End: CGPoint(x: 13, y: 12.5), tangent2End: CGPoint(x: 13, y: 2), radius: 2.5)
            notch.addLine(to: CGPoint(x: 13, y: 2))
            notch.closeSubpath()
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.addPath(notch)
            ctx.fillPath()
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "Notchodoro"
        return img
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

        if let v = UpdateChecker.shared.available {
            let update = ActionItem("Update Available: Notchodoro \(v)…") { UpdateChecker.shared.offerUpdate() }
            update.attributedTitle = NSAttributedString(string: update.title, attributes: [.font: NSFont.menuFont(ofSize: 0).bold])
            update.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)
            menu.addItem(update)
            menu.addItem(.separator())
        }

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
        menu.addItem(timerMenu())
        menu.addItem(themeMenu())
        menu.addItem(ActionItem("Settings…", key: ",") { [openSettings] in openSettings(nil) })
        menu.addItem(.separator())
        menu.addItem(ActionItem("Quit Notchodoro", key: "q") { NSApp.terminate(nil) })
    }

    private func addActions() {
        for a in engine.actions {
            let title = a.menuTitle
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

    /// Timer ▸ — which preset (durations) to use. Picking one applies from the next session.
    private func timerMenu() -> NSMenuItem {
        let store = Profiles.shared
        let parent = NSMenuItem(title: "Timer: \(store.timer.name) (\(store.timer.summary))", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false
        for p in store.timers {
            let i = ActionItem("\(p.name) — \(p.summary)") { store.selectTimer(p.id) }
            i.state = p.id == store.activeTimerID ? .on : .off
            sub.addItem(i)
        }
        sub.addItem(.separator())
        sub.addItem(ActionItem("Edit Timer Presets…") { [openSettings] in openSettings(.timers) })
        parent.submenu = sub
        return parent
    }

    /// Theme ▸ — colours, ring and alert style. Never changes timings.
    private func themeMenu() -> NSMenuItem {
        let store = Profiles.shared
        let parent = NSMenuItem(title: "Theme: \(store.theme.name)", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false
        for t in store.themes {
            let i = ActionItem(t.name) { store.selectTheme(t.id) }
            i.image = Self.swatch(t)
            i.state = t.id == store.activeThemeID ? .on : .off
            i.toolTip = "Focus ends: \(t.focusAlert.title) · Break ends: \(t.breakAlert.title)"
            sub.addItem(i)
        }
        sub.addItem(.separator())
        sub.addItem(ActionItem("Edit Themes…") { [openSettings] in openSettings(.themes) })
        parent.submenu = sub
        return parent
    }

    /// Three overlapping dots: focus, finished, overtime colours.
    private static func swatch(_ t: Theme) -> NSImage {
        let colors = [t.focus, t.done, t.overtime].map(\.nsColor)
        let d: CGFloat = 10, step: CGFloat = 7
        let size = NSSize(width: d + step * CGFloat(colors.count - 1), height: d)
        return NSImage(size: size, flipped: false) { _ in
            for (i, c) in colors.enumerated() {
                let r = NSRect(x: CGFloat(i) * step, y: 0, width: d, height: d)
                c.setFill()
                NSBezierPath(ovalIn: r).fill()
                NSColor.black.withAlphaComponent(0.25).setStroke()
                NSBezierPath(ovalIn: r.insetBy(dx: 0.25, dy: 0.25)).stroke()
            }
            return true
        }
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
        return "Cycle \(dots)"
    }

    private func confirmMenu(_ title: String, _ options: [(String, @MainActor () -> Void)]) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false
        for (t, h) in options { sub.addItem(ActionItem(t, handler: h)) }
        parent.submenu = sub
        return parent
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
