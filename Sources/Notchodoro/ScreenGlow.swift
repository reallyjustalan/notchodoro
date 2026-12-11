import AppKit
import QuartzCore

/// What the edge glow looks like (from the theme).
struct GlowLook: Equatable {
    var color: NSColor
    var size: Double      // depth multiplier
    var strength: Double  // brightness 0.2–1

    @MainActor init(theme: Theme, phase: Phase) {
        color = theme.overtimeColor(phase)
        size = theme.edgeSize
        strength = theme.edgeStrength
    }

    var key: String { "\(HexColor(color).hex)|\(size)|\(strength)" }
    static func == (a: GlowLook, b: GlowLook) -> Bool { a.key == b.key }
}

/// A soft glow around the edges of every screen, used when a timer reaches its end. Click-through.
/// Driven by an AlertConfig: brief (fade in, hold, fade out), steady (stay lit), or pulse.
@MainActor
final class ScreenGlow {
    private final class GlowPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    enum Mode { case off, brief, steady, pulse, preview }
    private(set) var mode = Mode.off
    private var look: GlowLook?
    private var configKey = ""
    private var panels: [(panel: GlowPanel, layer: CALayer)] = []
    private var pending: [DispatchWorkItem] = []
    private var liveUntil: Date?
    private var pulseLevel: Float = 1
    private var pulsePeriod: TimeInterval = 1.4

    /// Alert glows that last for the whole overtime.
    var isPersistent: Bool { mode == .steady || mode == .pulse }

    init() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
    }

    // MARK: - Alerts

    /// One-off glow when time's up (EdgeMode.brief).
    func brief(_ look: GlowLook, _ c: AlertConfig) {
        begin(.brief, look)
        let level = Float(c.brightness)
        fade(to: level, duration: c.fadeIn)
        after(c.fadeIn + 3) { self.fade(to: 0, duration: 1.4) }
        after(c.fadeIn + 4.5) { self.finish() }
    }

    /// Glow that lasts the whole overtime (EdgeMode.steady / .pulse). Safe to call every second.
    func persist(_ look: GlowLook, _ c: AlertConfig) {
        let key = "\(c.edges.rawValue)|\(c.brightness)|\(c.pulseEvery)"
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let target: Mode = (c.edges == .pulse && !reduceMotion) ? .pulse : .steady
        if mode == target && self.look == look && configKey == key { return } // already showing
        let restyle = isPersistent // already lit: just switch, don't replay the fade-in
        begin(target, look)
        configKey = key
        if target == .pulse {
            startPulsing(level: Float(c.brightness), period: c.pulseEvery)
        } else {
            fade(to: Float(c.brightness), duration: restyle ? 0.4 : c.fadeIn)
        }
    }

    func off() {
        guard mode != .off else { return }
        cancelPending()
        mode = .off
        liveUntil = nil
        fade(to: 0, duration: 0.6)
        after(0.7) { self.finish() }
    }

    // MARK: - Previews (Settings)

    /// Plays an alert once, sped up, and fades away. Returns how long it runs (for syncing the ring preview).
    @discardableResult
    func preview(_ look: GlowLook, _ c: AlertConfig) -> TimeInterval {
        guard !isPersistent else { return 3 } // a real alert is showing; don't fight it
        let fadeIn = min(c.fadeIn, 2.0)
        let level = Float(c.brightness)
        switch c.edges {
        case .off:
            off()
            return 3
        case .brief:
            begin(.preview, look)
            fade(to: level, duration: fadeIn)
            after(fadeIn + 2.2) { self.fade(to: 0, duration: 1.4) }
            after(fadeIn + 3.7) { self.finish() }
            return fadeIn + 2.2
        case .steady:
            begin(.preview, look)
            fade(to: level, duration: fadeIn)
            after(fadeIn + 2.5) { self.fade(to: 0, duration: 1.6) }
            after(fadeIn + 4.2) { self.finish() }
            return fadeIn + 2.5
        case .pulse:
            begin(.preview, look)
            startPulsing(level: level, period: c.pulseEvery)
            let run = max(3.5, c.pulseEvery * 3)
            after(run) { self.fade(to: 0, duration: 0.9) }
            after(run + 1.0) { self.finish() }
            return run
        }
    }

    /// Steady glow while an edge-glow setting is being dragged; fades ~1.5 s after the last call.
    func live(_ look: GlowLook) {
        guard !isPersistent else { return }
        if mode != .preview || liveUntil == nil {
            begin(.preview, look)
            fade(to: 0.7, duration: 0.3)
        } else if self.look != look {
            self.look = look
            for p in panels { paint(p.layer, look) }
        }
        liveUntil = Date().addingTimeInterval(1.5)
        after(1.6) { [weak self] in
            guard let self, let until = self.liveUntil, Date() >= until else { return }
            self.liveUntil = nil
            self.fade(to: 0, duration: 0.9)
            self.after(1.0) { if self.liveUntil == nil && self.mode == .preview { self.finish() } }
        }
    }

    // MARK: - Drawing

    private func begin(_ mode: Mode, _ look: GlowLook) {
        cancelPending()
        liveUntil = nil
        configKey = ""
        self.mode = mode
        self.look = look
        if panels.isEmpty { buildPanels() }
        for p in panels {
            p.layer.removeAnimation(forKey: "pulse")
            paint(p.layer, look)
            p.panel.orderFrontRegardless()
        }
    }

    private func startPulsing(level: Float, period: TimeInterval) {
        pulseLevel = level
        pulsePeriod = period
        for p in panels {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = level * 0.12
            a.toValue = level
            a.duration = period / 2
            a.autoreverses = true
            a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            p.layer.opacity = level
            p.layer.add(a, forKey: "pulse")
        }
    }

    private func finish() {
        mode = .off
        for p in panels {
            p.layer.removeAllAnimations()
            p.layer.opacity = 0
            p.panel.orderOut(nil)
        }
    }

    private func screensChanged() {
        let current = mode, l = look
        let level = panels.first?.layer.opacity ?? pulseLevel
        for p in panels { p.panel.orderOut(nil) }
        panels = []
        guard current != .off, let l else { return }
        begin(current, l)
        if current == .pulse { startPulsing(level: pulseLevel, period: pulsePeriod) } else {
            for p in panels { p.layer.opacity = level }
        }
    }

    private func buildPanels() {
        for screen in NSScreen.screens {
            let panel = GlowPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            panel.animationBehavior = .none
            // Above the menu bar, below the notch ring/card and menus.
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            panel.setFrame(screen.frame, display: false)

            let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.wantsLayer = true
            panel.contentView = view

            let glow = CALayer()
            glow.frame = view.bounds
            glow.opacity = 0
            glow.contentsScale = screen.backingScaleFactor
            view.layer?.addSublayer(glow)
            panels.append((panel, glow))
        }
    }

    /// Four edge gradients (colour → clear). Corners overlap, which reads as a natural vignette.
    private func paint(_ glow: CALayer, _ look: GlowLook) {
        let b = glow.bounds
        let depth = (min(b.width, b.height) * 0.085 * CGFloat(look.size)).rounded()
        let c = look.color.usingColorSpace(.sRGB) ?? look.color
        let a = CGFloat(look.strength)
        let colors = [c.withAlphaComponent(a).cgColor, c.withAlphaComponent(a * 0.35).cgColor, c.withAlphaComponent(0).cgColor]
        let edges: [(CGRect, CGPoint, CGPoint)] = [
            (CGRect(x: 0, y: b.height - depth, width: b.width, height: depth), CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0)), // top
            (CGRect(x: 0, y: 0, width: b.width, height: depth), CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 1)),                  // bottom
            (CGRect(x: 0, y: 0, width: depth, height: b.height), CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5)),                  // left
            (CGRect(x: b.width - depth, y: 0, width: depth, height: b.height), CGPoint(x: 1, y: 0.5), CGPoint(x: 0, y: 0.5)),   // right
        ]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.sublayers?.forEach { $0.removeFromSuperlayer() }
        for (frame, start, end) in edges {
            let g = CAGradientLayer()
            g.frame = frame
            g.colors = colors
            g.locations = [0, 0.3, 1]
            g.startPoint = start
            g.endPoint = end
            glow.addSublayer(g)
        }
        CATransaction.commit()
    }

    private func fade(to opacity: Float, duration: TimeInterval) {
        for p in panels {
            let layer = p.layer
            let from = layer.presentation()?.opacity ?? layer.opacity
            layer.removeAnimation(forKey: "pulse")
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = from
            a.toValue = opacity
            a.duration = duration
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.opacity = opacity
            CATransaction.commit()
            layer.add(a, forKey: "fade")
        }
    }

    private func after(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) {
        let item = DispatchWorkItem { MainActor.assumeIsolated { work() } }
        pending.append(item)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func cancelPending() {
        pending.forEach { $0.cancel() }
        pending = []
    }
}
