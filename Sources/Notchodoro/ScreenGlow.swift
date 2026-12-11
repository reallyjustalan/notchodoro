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
///
///   flash()   standard: fade in, hold a few seconds, fade out
///   hold()    maximal:  fade in, settle to a steady soft glow, stay until off()
///   pulse()   flashing: pulse until off() (steady instead if Reduce Motion is on)
///   gentle()  gentle:   fade in very slowly to a faint glow, stay until off()
@MainActor
final class ScreenGlow {
    private final class GlowPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    enum Mode { case off, flash, hold, pulse, gentle, preview }
    private(set) var mode = Mode.off
    private var look: GlowLook?
    private var panels: [(panel: GlowPanel, layer: CALayer)] = []
    private var pending: [DispatchWorkItem] = []
    private var liveUntil: Date?

    private static let peak: Float = 1.0
    private static let steady: Float = 0.55
    private static let faint: Float = 0.4

    /// Alert glows that last for the whole overtime.
    var isPersistent: Bool { mode == .hold || mode == .pulse || mode == .gentle }

    init() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
    }

    // MARK: - Alerts

    func flash(_ look: GlowLook) {
        begin(.flash, look)
        fade(to: Self.peak, duration: 0.6)
        after(3.0) { self.fade(to: 0, duration: 1.4) }
        after(4.5) { self.finish() }
    }

    func hold(_ look: GlowLook) {
        if mode == .hold && self.look == look { return } // already showing; stay steady
        let wasHolding = mode == .hold
        begin(.hold, look)
        if wasHolding {
            fade(to: Self.steady, duration: 0.4) // look changed only
        } else {
            fade(to: Self.peak, duration: 0.8)
            after(6) { self.fade(to: Self.steady, duration: 2.5) }
        }
    }

    func pulse(_ look: GlowLook) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return hold(look) }
        if mode == .pulse && self.look == look { return }
        begin(.pulse, look)
        startPulsing()
    }

    func gentle(_ look: GlowLook) {
        if mode == .gentle && self.look == look { return }
        let wasGentle = mode == .gentle
        begin(.gentle, look)
        fade(to: Self.faint, duration: wasGentle ? 0.4 : 45)
    }

    func off() {
        guard mode != .off else { return }
        cancelPending()
        mode = .off
        liveUntil = nil
        fade(to: 0, duration: 0.5)
        after(0.6) { self.finish() }
    }

    // MARK: - Previews (Settings)

    /// Plays an alert style once, sped up, then goes away.
    func preview(_ look: GlowLook, style: AlertStyle) {
        guard !isPersistent else { return } // a real alert is showing; don't fight it
        switch style {
        case .minimal:
            off()
        case .standard:
            flash(look)
            mode = .preview
        case .gentle:
            begin(.preview, look)
            fade(to: Self.faint, duration: 2.5)
            after(4) { self.fade(to: 0, duration: 1.5) }
            after(5.6) { self.finish() }
        case .maximal:
            begin(.preview, look)
            fade(to: Self.peak, duration: 0.8)
            after(2.5) { self.fade(to: Self.steady, duration: 1.5) }
            after(5.5) { self.fade(to: 0, duration: 1.2) }
            after(6.8) { self.finish() }
        case .flashing:
            begin(.preview, look)
            startPulsing()
            after(4.2) { self.fade(to: 0, duration: 0.6) }
            after(4.9) { self.finish() }
        }
    }

    /// Steady glow while a glow setting is being dragged; fades ~1.5 s after the last call.
    func live(_ look: GlowLook) {
        guard !isPersistent else { return }
        if mode != .preview || liveUntil == nil {
            begin(.preview, look)
            fade(to: Self.steady, duration: 0.3)
        } else if self.look != look {
            self.look = look
            for p in panels { paint(p.layer, look) }
        }
        liveUntil = Date().addingTimeInterval(1.5)
        after(1.6) { [weak self] in
            guard let self, let until = self.liveUntil, Date() >= until else { return }
            self.liveUntil = nil
            self.fade(to: 0, duration: 0.6)
            self.after(0.7) { if self.liveUntil == nil && self.mode == .preview { self.finish() } }
        }
    }

    // MARK: - Drawing

    private func begin(_ mode: Mode, _ look: GlowLook) {
        cancelPending()
        liveUntil = nil
        self.mode = mode
        self.look = look
        if panels.isEmpty { buildPanels() }
        for p in panels {
            p.layer.removeAnimation(forKey: "pulse")
            paint(p.layer, look)
            p.panel.orderFrontRegardless()
        }
    }

    private func startPulsing() {
        for p in panels {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 0.12
            a.toValue = 1.0
            a.duration = 0.7
            a.autoreverses = true
            a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            p.layer.opacity = 1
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
        for p in panels { p.panel.orderOut(nil) }
        panels = []
        guard current != .off, let l else { return }
        begin(current, l)
        if current == .pulse { startPulsing() } else {
            for p in panels { p.layer.opacity = current == .gentle ? Self.faint : Self.steady }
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
