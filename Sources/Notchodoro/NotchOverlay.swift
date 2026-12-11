import AppKit
import QuartzCore

/// Where the camera housing is, in global screen coordinates.
struct NotchGeometry {
    let screen: NSScreen
    let rect: NSRect
    let isRealNotch: Bool

    static func current() -> NotchGeometry? {
        // Prefer a screen with a real notch (built-in MacBook display).
        for s in NSScreen.screens where s.safeAreaInsets.top > 0 {
            guard let left = s.auxiliaryTopLeftArea, let right = s.auxiliaryTopRightArea else { continue }
            let h = s.safeAreaInsets.top
            let w = s.frame.width - left.width - right.width
            guard w > 0 else { continue }
            let rect = NSRect(x: s.frame.minX + left.width, y: s.frame.maxY - h, width: w, height: h)
            return NotchGeometry(screen: s, rect: rect, isRealNotch: true)
        }
        // Fallback: a "virtual notch" at the top centre of the main display.
        guard let s = NSScreen.screens.first else { return nil }
        let h = max(NSStatusBar.system.thickness, 22)
        let w: CGFloat = 180
        let rect = NSRect(x: s.frame.midX - w / 2, y: s.frame.maxY - h, width: w, height: h)
        return NotchGeometry(screen: s, rect: rect, isRealNotch: false)
    }
}

private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    // Allow positioning over the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// A click-through, always-on-top window that draws a progress bar around the notch.
/// It sweeps from the top-left, down and around, to the top-right, shifting colour
/// toward green; a full, steady green loop = phase complete.
///
/// Smoothness vs. cost: every redraw above the menu bar costs WindowServer time, so
/// instead of a 30–60 fps animation the bar advances in sub-pixel steps, only as often
/// as needed to look continuous (~1/s in a 25-min focus, a few/s in a short break).
@MainActor
final class NotchOverlay {
    /// Max distance the bar's head moves per redraw, in points (0.3pt ≈ 0.6px on Retina).
    private static let stepPoints: CGFloat = 0.3

    private let panel: OverlayPanel
    private let track = CAShapeLayer()
    private let bar = CAShapeLayer()
    private var observer: NSObjectProtocol?
    private var pathLength: CGFloat = 300

    // Current session, used by the render timer.
    private var phase: Phase = .idle
    private var startedAt = Date()
    private var planned: TimeInterval = 0
    private var isOvertime = false
    private var renderTimer: Timer?
    private var renderInterval: TimeInterval = 0
    private var lastDrawn: CGFloat = -1

    init() {
        panel = OverlayPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

        let view = NSView()
        view.wantsLayer = true
        panel.contentView = view
        for l in [track, bar] {
            l.fillColor = nil
            l.lineCap = .round
            l.lineJoin = .round
            l.actions = ["strokeEnd": NSNull(), "strokeColor": NSNull(), "shadowColor": NSNull()]
            view.layer?.addSublayer(l)
        }
        bar.strokeEnd = 0

        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        }
        layout()
    }

    // MARK: - Geometry

    /// Recompute window frame + path (screen change or ring setting change).
    func layout() {
        guard let g = NotchGeometry.current() else { return }
        let s = Settings.shared
        let w = CGFloat(s.ringWidth)          // visible thickness outside the notch
        let overfill = CGFloat(s.ringOverfill) // extra stroke hidden under the notch, so no gap
        let shift = CGFloat(s.ringGap)
        let glow = CGFloat(s.ringGlow)
        let strokeWidth = w + overfill
        // Centre line of the stroke relative to the notch edge (negative = inside the notch).
        // Stroke spans [edge - overfill, edge + w].
        let off = shift + (w - overfill) / 2
        let margin = ceil(max(0, shift + w) + glow * 2 + 4) // room for the glow to radiate

        let frame = NSRect(
            x: g.rect.minX - margin,
            y: g.rect.minY - margin,
            width: g.rect.width + 2 * margin,
            height: g.rect.height + margin)
        panel.setFrame(frame, display: false)

        let bounds = CGRect(origin: .zero, size: frame.size)
        let left = margin - off
        let right = margin + g.rect.width + off
        let bottom = margin - off
        let top = bounds.height + strokeWidth // start past the screen edge so the cap is hidden
        let radius = max(0.5, CGFloat(s.notchCornerRadius) + off)

        let path = CGMutablePath()
        path.move(to: CGPoint(x: left, y: top))
        path.addArc(tangent1End: CGPoint(x: left, y: bottom), tangent2End: CGPoint(x: right, y: bottom), radius: radius)
        path.addArc(tangent1End: CGPoint(x: right, y: bottom), tangent2End: CGPoint(x: right, y: top), radius: radius)
        path.addLine(to: CGPoint(x: right, y: top))
        pathLength = 2 * (top - bottom - radius) + (right - left - 2 * radius) + .pi * radius

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [track, bar] {
            l.frame = bounds
            l.path = path
            l.lineWidth = strokeWidth
            l.contentsScale = g.screen.backingScaleFactor
        }
        // Glow: a soft halo in the bar's colour; the unfilled track gets a fainter one.
        bar.shadowOffset = .zero
        bar.shadowRadius = glow
        bar.shadowOpacity = glow > 0 ? 1 : 0
        track.shadowOffset = .zero
        track.shadowRadius = glow
        track.shadowOpacity = glow > 0 ? 0.5 : 0
        track.shouldRasterize = true // static between phases, so cache it (incl. glow)
        track.rasterizationScale = g.screen.backingScaleFactor
        CATransaction.commit()

        renderInterval = 0 // recompute step rate for the new path length
        lastDrawn = -1
        track.strokeColor = nil // re-tint on the next update (theme may have changed)
    }

    // MARK: - State (called once a second by the engine)

    func update(phase: Phase, startedAt: Date, planned: TimeInterval, overtime: TimeInterval?) {
        if phase == .idle && !Settings.shared.showRingWhenIdle {
            if panel.isVisible { panel.orderOut(nil) }
        } else if !panel.isVisible {
            panel.orderFrontRegardless()
        }

        let sessionChanged = phase != self.phase || startedAt != self.startedAt
        self.phase = phase
        self.startedAt = startedAt
        self.planned = planned
        let overtimeChanged = (overtime != nil) != isOvertime
        isOvertime = overtime != nil
        if sessionChanged || overtimeChanged { lastDrawn = -1 }

        if sessionChanged || track.strokeColor == nil {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            // Unfilled part: a lighter tint of the phase colour (red = focus, blue = break).
            let tint = (phase.color.blended(withFraction: 0.2, of: .white) ?? phase.color)
                .withAlphaComponent(phase == .idle ? 0.45 : 0.55).cgColor
            track.strokeColor = tint
            track.shadowColor = tint
            CATransaction.commit()
        }

        if phase == .idle {
            stopRendering()
            draw(progress: 0)
        } else if overtime != nil {
            // Done: hold a steady full loop (no flashing; static = no redraws).
            // Focus overtime is purple, break overtime stays green.
            stopRendering()
            draw(progress: 1)
        } else {
            startRendering()
        }
    }

    // MARK: - Smooth fill

    private func startRendering() {
        guard planned > 0 else { return }
        let speed = pathLength / CGFloat(planned) // points per second
        let interval = min(1.0, max(1.0 / 30, TimeInterval(Self.stepPoints / speed)))
        if renderTimer != nil && abs(interval - renderInterval) < 0.001 { return }
        renderTimer?.invalidate()
        renderInterval = interval
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.renderTick() }
        }
        t.tolerance = interval * 0.1
        RunLoop.main.add(t, forMode: .common)
        renderTimer = t
        renderTick()
    }

    private func stopRendering() {
        renderTimer?.invalidate()
        renderTimer = nil
        renderInterval = 0
    }

    private func renderTick() {
        guard phase != .idle, planned > 0 else { return }
        let p = min(1, max(0, Date().timeIntervalSince(startedAt) / planned))
        draw(progress: CGFloat(p))
    }

    private func draw(progress p: CGFloat) {
        // Skip if the head would move less than ~0.1pt (no visible change, no redraw).
        if lastDrawn >= 0 && abs(p - lastDrawn) * pathLength < 0.1 { return }
        lastDrawn = p
        let c = phase.displayColor(progress: Double(p), overtime: isOvertime).cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bar.strokeEnd = phase == .idle ? 0 : p
        bar.strokeColor = c
        bar.shadowColor = c
        CATransaction.commit()
    }
}
