import AppKit
import QuartzCore

/// A soft glow around the edges of every screen, used when a timer reaches its end.
/// Click-through and never flashes: it fades in, optionally settles to a softer steady level, and fades out.
///
///   flash()  standard alert: fade in, hold a few seconds, fade out.
///   hold()   maximal alert: fade in, settle to a steady soft glow, stay until off().
@MainActor
final class ScreenGlow {
    private final class GlowPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    private enum Mode { case off, flash, hold }
    private var mode = Mode.off
    private var colorHex = ""
    private var panels: [(panel: GlowPanel, layer: CALayer)] = []
    private var pending: [DispatchWorkItem] = []

    /// Peak brightness when the glow arrives, and the steady level `hold` settles to.
    private static let peak: Float = 1.0
    private static let steady: Float = 0.55

    var isHolding: Bool { mode == .hold }

    init() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
    }

    // MARK: - API

    func flash(_ color: NSColor) {
        cancelPending()
        mode = .flash
        show(color)
        fade(to: Self.peak, duration: 0.6)
        after(3.0) { self.fade(to: 0, duration: 1.4) }
        after(4.5) { self.finish() }
    }

    func hold(_ color: NSColor) {
        let hex = HexColor(color).hex
        if mode == .hold && hex == colorHex { return } // already showing; stay steady (no re-animation)
        let wasHolding = mode == .hold
        cancelPending()
        mode = .hold
        show(color)
        if wasHolding {
            fade(to: Self.steady, duration: 0.4) // colour change only
        } else {
            fade(to: Self.peak, duration: 0.8)
            after(6) { self.fade(to: Self.steady, duration: 2.5) }
        }
    }

    func off() {
        guard mode != .off else { return }
        cancelPending()
        mode = .off
        fade(to: 0, duration: 0.5)
        after(0.6) { self.finish() }
    }

    /// Settings → "Preview": shows what a theme's alert looks like, then goes away.
    func preview(_ color: NSColor, style: AlertStyle) {
        switch style {
        case .minimal: off()
        case .standard: flash(color)
        case .maximal:
            cancelPending()
            mode = .flash
            show(color)
            fade(to: Self.peak, duration: 0.8)
            after(2.5) { self.fade(to: Self.steady, duration: 1.5) }
            after(5.5) { self.fade(to: 0, duration: 1.2) }
            after(6.8) { self.finish() }
        }
    }

    // MARK: - Drawing

    private func show(_ color: NSColor) {
        colorHex = HexColor(color).hex
        if panels.isEmpty { buildPanels() }
        for p in panels {
            paint(p.layer, color: color)
            p.panel.orderFrontRegardless()
        }
    }

    private func finish() {
        mode = .off
        for p in panels { p.panel.orderOut(nil) }
    }

    private func screensChanged() {
        let visible = mode != .off
        for p in panels { p.panel.orderOut(nil) }
        panels = []
        if visible, !colorHex.isEmpty {
            let opacity = mode == .hold ? Self.steady : Self.peak
            show(HexColor(colorHex).nsColor)
            for p in panels { p.layer.opacity = opacity }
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
            // Above the menu bar, below the notch ring/tab and menus.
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
    private func paint(_ glow: CALayer, color: NSColor) {
        let b = glow.bounds
        let depth = (min(b.width, b.height) * 0.085).rounded()
        let c = color.usingColorSpace(.sRGB) ?? color
        let colors = [c.withAlphaComponent(0.9).cgColor, c.withAlphaComponent(0.32).cgColor, c.withAlphaComponent(0).cgColor]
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
