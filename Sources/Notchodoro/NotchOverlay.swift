import AppKit
import QuartzCore

/// Where the camera housing is, in global screen coordinates. On displays without a notch this is a
/// "virtual notch" at the top centre of the menu-bar screen (and the overlay draws one there).
struct NotchGeometry {
    let screen: NSScreen
    let rect: NSRect
    let isRealNotch: Bool

    @MainActor static func current() -> NotchGeometry? {
        // Prefer a screen with a real notch (built-in MacBook display).
        if !Settings.shared.simulateNoNotch {
            for s in NSScreen.screens where s.safeAreaInsets.top > 0 {
                guard let left = s.auxiliaryTopLeftArea, let right = s.auxiliaryTopRightArea else { continue }
                let h = s.safeAreaInsets.top
                let w = s.frame.width - left.width - right.width
                guard w > 0 else { continue }
                let rect = NSRect(x: s.frame.minX + left.width, y: s.frame.maxY - h, width: w, height: h)
                return NotchGeometry(screen: s, rect: rect, isRealNotch: true)
            }
        }
        // No notch: the screen with the menu bar (first), notch-sized area at top centre.
        guard let s = NSScreen.screens.first else { return nil }
        let menuBar = s.frame.maxY - s.visibleFrame.maxY
        let h = max(menuBar > 0 ? menuBar : NSStatusBar.system.thickness, 24)
        let w: CGFloat = 190
        let rect = NSRect(x: (s.frame.midX - w / 2).rounded(), y: s.frame.maxY - h, width: w, height: h)
        return NotchGeometry(screen: s, rect: rect, isRealNotch: false)
    }

    @MainActor static var anyRealNotch: Bool { NSScreen.screens.contains { $0.safeAreaInsets.top > 0 } }
}

private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    // Allow positioning over the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// A click-through, always-on-top window that draws the progress line: around the notch
/// (sweeping from top-left, down and around, to top-right) or along the top edge of the screen.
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
    private let fakeNotch = CAShapeLayer() // drawn on displays without a notch
    private var observer: NSObjectProtocol?
    private var pathLength: CGFloat = 300

    // Current session, used by the render timer.
    private var phase: Phase = .idle
    private var startedAt = Date()
    private var planned: TimeInterval = 0
    private var overtime: TimeInterval?
    private var renderTimer: Timer?
    private var renderInterval: TimeInterval = 0
    private var lastDrawn: CGFloat = -1
    private var lastColor = ""

    // Live preview (Settings). Sweep: loops fill → overtime until shortly after the last change.
    // Alert: full ring easing from "finished" into the overtime colour, in step with the edge-glow preview.
    private enum PreviewKind { case sweep, alert(Phase, ease: TimeInterval) }
    private var previewKind = PreviewKind.sweep
    private var previewUntil: Date?
    private var previewStarted = Date()
    private var previewTimer: Timer?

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
        // On top of the ring, so the part of the stroke "under the notch" is hidden just like on a real one.
        fakeNotch.fillColor = NSColor.black.cgColor
        fakeNotch.isHidden = true
        view.layer?.addSublayer(fakeNotch)
        bar.strokeEnd = 0

        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        }
        layout()
    }

    // MARK: - Geometry

    /// Recompute window frame + path (screen change or settings/theme change).
    func layout() {
        guard let g = NotchGeometry.current() else { return }
        let s = Settings.shared
        let w = CGFloat(s.ringWidth)          // visible thickness
        let glow = CGFloat(s.ringGlow)
        let path = CGMutablePath()
        var strokeWidth = w
        let frame: NSRect

        if s.ringShape == .topEdge {
            // Straight line along the top of the screen, filling left → right.
            let sf = g.screen.frame
            let h = ceil(w + glow * 2 + 4)
            frame = NSRect(x: sf.minX, y: sf.maxY - h, width: sf.width, height: h)
            let y = h - w / 2
            path.move(to: CGPoint(x: -w, y: y)) // caps start/end off-screen
            path.addLine(to: CGPoint(x: sf.width + w, y: y))
            pathLength = sf.width + 2 * w
            fakeNotch.isHidden = true
        } else {
            let overfill = CGFloat(s.ringOverfill) // extra stroke hidden under the notch, so no gap
            let shift = CGFloat(s.ringGap)
            strokeWidth = w + overfill
            // Centre line of the stroke relative to the notch edge (negative = inside the notch).
            // Stroke spans [edge - overfill, edge + w].
            let off = shift + (w - overfill) / 2
            let margin = ceil(max(0, shift + w) + glow * 2 + 4) // room for the glow to radiate
            frame = NSRect(x: g.rect.minX - margin, y: g.rect.minY - margin,
                           width: g.rect.width + 2 * margin, height: g.rect.height + margin)

            let top = frame.height + strokeWidth // start past the screen edge so the cap is hidden
            let corner = CGFloat(s.notchCornerRadius)
            let radius = max(0.5, corner + off)
            let (left, right, bottom) = (margin - off, margin + g.rect.width + off, margin - off)
            path.move(to: CGPoint(x: left, y: top))
            path.addArc(tangent1End: CGPoint(x: left, y: bottom), tangent2End: CGPoint(x: right, y: bottom), radius: radius)
            path.addArc(tangent1End: CGPoint(x: right, y: bottom), tangent2End: CGPoint(x: right, y: top), radius: radius)
            path.addLine(to: CGPoint(x: right, y: top))
            pathLength = 2 * (top - bottom - radius) + (right - left - 2 * radius) + .pi * radius

            // No hardware notch: draw one, so the ring has something to wrap.
            fakeNotch.isHidden = g.isRealNotch
            if !g.isRealNotch {
                let n = CGMutablePath()
                let (l, r, b, t) = (margin, margin + g.rect.width, margin, frame.height + 1)
                let cr = max(0.5, corner)
                n.move(to: CGPoint(x: l, y: t))
                n.addArc(tangent1End: CGPoint(x: l, y: b), tangent2End: CGPoint(x: r, y: b), radius: cr)
                n.addArc(tangent1End: CGPoint(x: r, y: b), tangent2End: CGPoint(x: r, y: t), radius: cr)
                n.addLine(to: CGPoint(x: r, y: t))
                n.closeSubpath()
                fakeNotch.path = n
            }
        }
        panel.setFrame(frame, display: false)

        let bounds = CGRect(origin: .zero, size: frame.size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [track, bar, fakeNotch] {
            l.frame = bounds
            l.contentsScale = g.screen.backingScaleFactor
        }
        for l in [track, bar] {
            l.path = path
            l.lineWidth = strokeWidth
        }
        // Glow: a soft halo in the bar's colour; the unfilled track gets a fainter one.
        bar.shadowOffset = .zero
        bar.shadowRadius = glow
        bar.shadowOpacity = glow > 0 ? 1 : 0
        track.shadowOffset = .zero
        track.shadowRadius = glow
        // The unfilled part's halo follows its opacity, so a dim track stays dim.
        track.shadowOpacity = glow > 0 ? Float(min(0.5, s.theme.trackOpacity * 0.8)) : 0
        track.shouldRasterize = true // static between phases, so cache it (incl. glow)
        track.rasterizationScale = g.screen.backingScaleFactor
        CATransaction.commit()

        renderInterval = 0 // recompute step rate for the new path length
        lastDrawn = -1
        track.strokeColor = nil // re-tint on the next update (theme may have changed)
    }

    // MARK: - State (called once a second by the engine)

    func update(phase: Phase, startedAt: Date, planned: TimeInterval, overtime: TimeInterval?) {
        let sessionChanged = phase != self.phase || startedAt != self.startedAt
        self.phase = phase
        self.startedAt = startedAt
        self.planned = planned
        self.overtime = overtime
        if sessionChanged { lastDrawn = -1 }
        guard previewUntil == nil else { return } // a live preview owns the ring for now

        if phase == .idle && !Settings.shared.showRingWhenIdle {
            if panel.isVisible { panel.orderOut(nil) }
        } else if !panel.isVisible {
            panel.orderFrontRegardless()
        }

        if sessionChanged || track.strokeColor == nil { tintTrack(for: phase) }

        if phase == .idle {
            stopRendering()
            draw(progress: 0, color: phase.color)
        } else if let ot = overtime {
            // Done: hold a steady full loop (no flashing; static = no redraws once the colour settles).
            // With a ring ease, it moves from "finished" to the overtime colour over that many seconds.
            stopRendering()
            draw(progress: 1, color: Settings.shared.theme.overtimeColor(phase, after: ot))
        } else {
            startRendering()
        }
    }

    private func tintTrack(for phase: Phase) {
        let theme = Settings.shared.theme
        let base = theme.color(phase)
        let alpha = CGFloat(theme.trackOpacity) * (phase == .idle ? 0.8 : 1)
        let tint = (base.blended(withFraction: 0.2, of: .white) ?? base).withAlphaComponent(alpha).cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.strokeColor = tint
        track.shadowColor = tint
        CATransaction.commit()
    }

    // MARK: - Live preview

    /// Shows the current theme on the real ring: a looping fill → overtime sweep.
    /// Each call extends it; ~2.5 s after the last change the ring fades back to its real state.
    func preview() {
        if case .alert = previewKind, previewUntil != nil { previewStarted = Date() }
        previewKind = .sweep
        beginPreview(until: Date().addingTimeInterval(2.5))
    }

    /// Shows what the ring does when `phase` ends: full ring, easing into the overtime colour.
    func previewAlert(_ phase: Phase, duration: TimeInterval) {
        let ease = Settings.shared.theme.alert(for: phase).ringEase
        previewKind = .alert(phase, ease: ease > 0 ? min(ease, 2.5) : 0)
        previewStarted = Date()
        beginPreview(until: Date().addingTimeInterval(max(2.5, duration)))
    }

    private func beginPreview(until: Date) {
        if previewUntil == nil {
            previewStarted = Date()
            stopRendering()
            let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.previewTick() }
            }
            RunLoop.main.add(t, forMode: .common)
            previewTimer = t
        }
        previewUntil = until
        panel.alphaValue = 1
        if !panel.isVisible { panel.orderFrontRegardless() }
        if case .alert(let phase, _) = previewKind { tintTrack(for: phase) } else { tintTrack(for: .work) }
        lastDrawn = -1
        previewTick()
    }

    private func previewTick() {
        guard let until = previewUntil else { return }
        let now = Date()
        if now >= until { return endPreview() }
        let theme = Settings.shared.theme
        let elapsed = now.timeIntervalSince(previewStarted)
        switch previewKind {
        case .sweep:
            if track.strokeColor == nil { tintTrack(for: .work) } // re-laid out mid-preview
            let t = elapsed.truncatingRemainder(dividingBy: 3.2)
            if t < 2.4 {
                let p = t / 2.4
                draw(progress: CGFloat(p), color: theme.progressColor(.work, p), force: true)
            } else {
                draw(progress: 1, color: theme.overtimeColor(.work), force: true)
            }
        case .alert(let phase, let ease):
            if track.strokeColor == nil { tintTrack(for: phase) }
            // A beat of "finished", then into the overtime colour (eased or instant).
            let t = elapsed - 0.5
            let c = t <= 0 ? theme.done.nsColor
                : ease > 0 ? theme.mix(theme.done.nsColor, theme.overtimeColor(phase), CGFloat(min(1, t / ease)))
                : theme.overtimeColor(phase)
            draw(progress: 1, color: c, force: true)
        }
    }

    /// Fades from the preview back to the real state instead of snapping.
    private func endPreview() {
        previewUntil = nil
        previewTimer?.invalidate()
        previewTimer = nil
        let fromEnd = bar.presentation()?.strokeEnd ?? bar.strokeEnd
        let fromColor = bar.strokeColor, fromTrack = track.strokeColor

        if phase == .idle && !Settings.shared.showRingWhenIdle {
            // The ring is normally hidden: fade the whole thing out.
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.9; panel.animator().alphaValue = 0 }) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.previewUntil == nil else { return }
                    self.panel.orderOut(nil)
                    self.panel.alphaValue = 1
                    self.lastDrawn = -1
                    self.track.strokeColor = nil
                    self.update(phase: self.phase, startedAt: self.startedAt, planned: self.planned, overtime: self.overtime)
                }
            }
            return
        }

        lastDrawn = -1
        track.strokeColor = nil
        update(phase: phase, startedAt: startedAt, planned: planned, overtime: overtime) // jump the model to reality…
        // …and animate the visible layers there.
        func animate(_ layer: CALayer, _ key: String, from: Any?, to: Any?) {
            let a = CABasicAnimation(keyPath: key)
            a.fromValue = from
            a.toValue = to
            a.duration = 0.9
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(a, forKey: "previewEnd-" + key)
        }
        animate(bar, "strokeEnd", from: fromEnd, to: bar.strokeEnd)
        animate(bar, "strokeColor", from: fromColor, to: bar.strokeColor)
        animate(bar, "shadowColor", from: fromColor, to: bar.shadowColor)
        animate(track, "strokeColor", from: fromTrack, to: track.strokeColor)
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
        guard phase != .idle, planned > 0, previewUntil == nil else { return }
        let p = min(1, max(0, Date().timeIntervalSince(startedAt) / planned))
        draw(progress: CGFloat(p), color: phase.progressColor(p))
    }

    private func draw(progress p: CGFloat, color: NSColor, force: Bool = false) {
        let hex = HexColor(color).hex
        // Skip if the head would move less than ~0.1pt and the colour is unchanged (no visible change, no redraw).
        if !force && lastDrawn >= 0 && abs(p - lastDrawn) * pathLength < 0.1 && hex == lastColor { return }
        lastDrawn = p
        lastColor = hex
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bar.strokeEnd = (phase == .idle && previewUntil == nil) ? 0 : p
        bar.strokeColor = color.cgColor
        bar.shadowColor = color.cgColor
        CATransaction.commit()
    }
}
