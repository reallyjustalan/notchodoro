import AppKit

// MARK: - Window + view plumbing

/// Borderless, non-activating panel that sits above the menu bar and never steals focus.
private final class FloatingPanel: NSPanel {
    init(level offset: Int) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        ignoresMouseEvents = false // explicit: capture the mouse even over transparent pixels
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + offset)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Reports mouse enter/exit.
private class HoverView: NSView {
    var onEnter: (() -> Void)?
    var onExit: (() -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { onEnter?() }
    override func mouseExited(with event: NSEvent) { onExit?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Native-looking capsule button (macOS 26 style): filled, no outline, medium-weight label.
/// Primary = tinted with white text; secondary = subtle system fill. Hover + press feedback,
/// pointing-hand cursor, and works on first click in a non-key panel.
private final class PillButton: NSButton {
    enum Kind { case primary(NSColor), secondary, armed }

    static let height: CGFloat = 28
    static let hPadding: CGFloat = 14

    var handler: (() -> Void)?
    private var kind: Kind = .secondary
    private var hovering = false
    private var pressing = false

    init() {
        super.init(frame: .zero)
        isBordered = false
        focusRingType = .none
        wantsLayer = true
        target = self
        action = #selector(fire)
        font = .systemFont(ofSize: 12, weight: .medium)
        lineBreakMode = .byTruncatingTail
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(title: String, kind: Kind) {
        self.kind = kind
        self.title = title
        image = nil
        refreshLook()
    }

    func configure(symbol: String) {
        kind = .secondary
        title = ""
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        imagePosition = .imageOnly
        refreshLook()
    }

    /// Width the label needs, including capsule padding.
    var fittingWidth: CGFloat {
        let text = (title as NSString).size(withAttributes: [.font: font ?? .systemFont(ofSize: 12)]).width
        return ceil(text) + Self.hPadding * 2
    }

    override var intrinsicContentSize: NSSize { NSSize(width: fittingWidth, height: Self.height) }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }

    private func refreshLook() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let fill: NSColor, text: NSColor
            switch kind {
            case .primary(let tint):
                let base = tint.usingColorSpace(.deviceRGB).map {
                    NSColor(hue: $0.hueComponent, saturation: $0.saturationComponent,
                            brightness: $0.brightnessComponent * 0.9, alpha: 1)
                } ?? tint
                fill = hovering ? (base.blended(withFraction: 0.12, of: .white) ?? base) : base
                text = .white
            case .armed:
                fill = hovering ? (NSColor.systemOrange.blended(withFraction: 0.12, of: .white) ?? .systemOrange) : .systemOrange
                text = .white
            case .secondary:
                fill = NSColor.labelColor.withAlphaComponent(hovering ? 0.16 : 0.09)
                text = .labelColor
            }
            layer?.backgroundColor = fill.cgColor
            contentTintColor = text
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            para.lineBreakMode = .byTruncatingTail
            attributedTitle = NSAttributedString(string: title, attributes: [
                .foregroundColor: text,
                .font: font ?? NSFont.systemFont(ofSize: 12, weight: .medium),
                .paragraphStyle: para,
            ])
            alphaValue = pressing ? 0.72 : 1
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshLook()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovering = true; NSCursor.pointingHand.set(); refreshLook() }
    override func mouseExited(with event: NSEvent) { hovering = false; NSCursor.arrow.set(); refreshLook() }
    override func mouseDown(with event: NSEvent) {
        pressing = true; refreshLook()
        super.mouseDown(with: event) // tracks until mouse up; fires action if released inside
        pressing = false; refreshLook()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    @objc private func fire() { handler?() }
}

private func label(size: CGFloat, weight: NSFont.Weight, mono: Bool = false) -> NSTextField {
    let l = NSTextField(labelWithString: "")
    l.font = mono ? .monospacedDigitSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
    l.textColor = .labelColor
    l.lineBreakMode = .byTruncatingTail
    l.maximumNumberOfLines = 1
    l.cell?.truncatesLastVisibleLine = true
    return l
}

/// Phase colours are bright for the ring; darken them a touch on light glass so text stays readable.
private func readable(_ c: NSColor) -> NSColor {
    NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        guard !dark, let rgb = c.usingColorSpace(.deviceRGB) else { return c }
        return NSColor(hue: rgb.hueComponent, saturation: min(1, rgb.saturationComponent + 0.1),
                       brightness: rgb.brightnessComponent * 0.68, alpha: 1)
    }
}

// MARK: - The tab

/// A small floating glass card under the notch ring, shown while you hover the notch.
/// Shows phase + countdown and the next steps as buttons; ⋯ opens the full menu.
@MainActor
final class NotchTab {
    // Layout grid (points). Everything aligns to `pad` on both sides.
    private enum M {
        static let pad: CGFloat = 16
        static let top: CGFloat = 14
        static let bottom: CGFloat = 14
        static let header: CGFloat = 22   // header row height (= ⋯ button size)
        static let time: CGFloat = 32     // countdown row height
        static let buttonGap: CGFloat = 8
        static let minWidth: CGFloat = 248
        static let maxWidth: CGFloat = 340
        static let gapBelowRing: CGFloat = 6
        static let textInset: CGFloat = 2 // NSTextField draws text 2pt in from its frame
    }

    private let engine: PomodoroEngine
    private let log: SessionLog
    private let openMenu: (NSView) -> Void

    private let zone = FloatingPanel(level: 3)  // invisible hover target over the notch
    private let panel = FloatingPanel(level: 2) // the card (under the ring's level)
    private let root = HoverView()
    private let content = NSView()
    private var background: NSView?
    private var backgroundStyle = ""

    private let titleLabel = label(size: 11, weight: .semibold)
    private let cycleLabel = label(size: 9, weight: .regular)
    private let timeLabel = label(size: 26, weight: .medium, mono: true)
    private let subLabel = label(size: 11, weight: .regular)
    private let buttonRow = NSStackView()
    private let menuButton = PillButton()

    private var anchor: (midX: CGFloat, top: CGFloat, minWidth: CGFloat)?
    private var cardWidth: CGFloat = M.minWidth
    private var compact = false

    private var actions: [SessionAction] = []
    private var actionsSignature = ""
    private var armedIndex: Int?
    private var disarmWork: DispatchWorkItem?
    private var showWork: DispatchWorkItem?
    private var hideWork: DispatchWorkItem?
    private var menuShowing = false
    private(set) var isOpen = false

    init(engine: PomodoroEngine, log: SessionLog, openMenu: @escaping (NSView) -> Void) {
        self.engine = engine
        self.log = log
        self.openMenu = openMenu

        // Hover zone: transparent, over the notch (+ ring band).
        let zoneView = HoverView()
        zoneView.wantsLayer = true
        zoneView.layer?.backgroundColor = NSColor(white: 0, alpha: 0.001).cgColor
        zoneView.onEnter = { [weak self] in self?.hoverEntered() }
        zoneView.onExit = { [weak self] in self?.scheduleHideCheck() }
        zone.contentView = zoneView

        // Card: hover-tracking root -> background (glass / frosted) -> content.
        root.onEnter = { [weak self] in self?.cancelHide() }
        root.onExit = { [weak self] in self?.scheduleHideCheck() }
        panel.contentView = root

        titleLabel.textColor = .secondaryLabelColor
        cycleLabel.alignment = .right
        cycleLabel.textColor = .tertiaryLabelColor
        subLabel.alignment = .right
        subLabel.textColor = .secondaryLabelColor
        menuButton.configure(symbol: "ellipsis")
        menuButton.toolTip = "Settings, log, quit"
        menuButton.handler = { [weak self] in self?.showMenu() }

        buttonRow.orientation = .horizontal
        buttonRow.distribution = .fillEqually
        buttonRow.alignment = .centerY
        buttonRow.spacing = M.buttonGap

        [titleLabel, cycleLabel, menuButton, timeLabel, subLabel, buttonRow].forEach(content.addSubview)
        layout()
    }

    // MARK: Layout

    func layout() {
        guard let g = NotchGeometry.current() else { return }
        let st = Settings.shared
        let ring = CGFloat(st.ringWidth) + CGFloat(max(0, st.ringGap)) // visible ring band
        let n = g.rect
        zone.setFrame(NSRect(x: n.minX - ring, y: n.minY - ring, width: n.width + 2 * ring, height: n.height + ring), display: false)

        // Floating card centred under the ring; at least as wide as the ring.
        anchor = (n.midX, n.minY - ring - M.gapBelowRing, max(n.width + 2 * ring, M.minWidth))
        installBackgroundIfNeeded()
        applyFrame()

        if st.notchTabOnHover {
            zone.orderFrontRegardless()
        } else {
            zone.orderOut(nil)
            hide()
        }
    }

    private var cardHeight: CGFloat {
        let body = compact ? 10 : 2 + M.time + 8 // idle has no countdown row
        return M.top + M.header + body + PillButton.height + M.bottom
    }

    /// Card hangs from `anchor.top`, centred; width fits the buttons, height fits the state.
    private func applyFrame() {
        guard let a = anchor else { return }
        let w = max(a.minWidth, cardWidth), h = cardHeight
        panel.setFrame(NSRect(x: (a.midX - w / 2).rounded(), y: a.top - h, width: w, height: h), display: true)
        layoutContent(width: w, height: h)
    }

    private func layoutContent(width w: CGFloat, height h: CGFloat) {
        let pad = M.pad, inset = M.textInset

        // Header row: title (left) · cycle dots + ⋯ (right), all vertically centred.
        let headerY = h - M.top - M.header
        let menuSize = M.header
        menuButton.frame = NSRect(x: w - pad - menuSize, y: headerY, width: menuSize, height: menuSize)
        let dotsW: CGFloat = 52
        cycleLabel.frame = centred(NSRect(x: w - pad - menuSize - 8 - dotsW, y: headerY, width: dotsW, height: M.header), label: cycleLabel)
        titleLabel.frame = centred(NSRect(x: pad - inset, y: headerY, width: w - 2 * pad - menuSize - dotsW - 16 + inset, height: M.header), label: titleLabel)

        // Countdown row: big time (left) · end time (right), sharing a vertical centre.
        let timeY = headerY - 2 - M.time
        timeLabel.frame = centred(NSRect(x: pad - inset, y: timeY, width: (w - 2 * pad) * 0.55, height: M.time), label: timeLabel)
        let subX = pad + (w - 2 * pad) * 0.55
        subLabel.frame = centred(NSRect(x: subX, y: timeY, width: w - pad - subX + inset, height: M.time), label: subLabel)

        // Buttons: full content width.
        buttonRow.frame = NSRect(x: pad, y: M.bottom, width: w - 2 * pad, height: PillButton.height)
    }

    /// Vertically centres a single-line label inside `row`.
    private func centred(_ row: NSRect, label: NSTextField) -> NSRect {
        let lh = ceil(label.intrinsicContentSize.height)
        return NSRect(x: row.minX, y: (row.midY - lh / 2).rounded(), width: row.width, height: lh)
    }

    /// Clear glass (most see-through), regular glass, or classic frosted blur.
    private func installBackgroundIfNeeded() {
        var style = Settings.shared.tabBackground
        if #unavailable(macOS 26.0) { style = "frosted" }
        guard style != backgroundStyle else { return }
        backgroundStyle = style
        background?.removeFromSuperview()
        content.removeFromSuperview()

        let bg: NSView
        if #available(macOS 26.0, *), style != "frosted" {
            let glass = NSGlassEffectView()
            glass.cornerRadius = 20
            glass.style = style == "clear" ? .clear : .regular
            glass.contentView = content
            bg = glass
        } else {
            let blur = NSVisualEffectView()
            blur.material = .hudWindow
            blur.blendingMode = .behindWindow
            blur.state = .active
            blur.wantsLayer = true
            blur.layer?.cornerRadius = 20
            blur.layer?.masksToBounds = true
            content.frame = blur.bounds
            content.autoresizingMask = [.width, .height]
            blur.addSubview(content)
            bg = blur
        }
        bg.frame = root.bounds
        bg.autoresizingMask = [.width, .height]
        root.addSubview(bg)
        background = bg
    }

    // MARK: Show / hide

    private func hoverEntered() {
        cancelHide()
        guard !isOpen else { return }
        showWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.zone.frame.contains(NSEvent.mouseLocation) else { return }
            self.show()
        }
        showWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work) // ignore quick fly-bys
    }

    private func show() {
        isOpen = true
        actionsSignature = "" // force fresh buttons
        refresh()
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 1 }
    }

    private func hide() {
        guard isOpen else { return }
        isOpen = false
        disarm()
        panel.orderOut(nil)
    }

    private func cancelHide() {
        hideWork?.cancel()
        hideWork = nil
    }

    private func scheduleHideCheck() {
        showWork?.cancel()
        cancelHide()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.menuShowing else { return }
            // The gap between ring and card counts as "inside" so you can move down freely.
            let bridge = self.zone.frame.union(self.panel.frame)
            if !bridge.contains(NSEvent.mouseLocation) { self.hide() }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func showMenu() {
        menuShowing = true
        openMenu(menuButton) // blocks until the menu closes
        menuShowing = false
        scheduleHideCheck()
    }

    // MARK: Content (called every second while open)

    func refresh() {
        guard isOpen else { return }
        let e = engine
        let s = Settings.shared

        let every = s.longBreakEvery, done = min(e.completedInCycle, every)
        cycleLabel.stringValue = String(repeating: "●", count: done) + String(repeating: "○", count: every - done)
        cycleLabel.toolTip = "\(done) of \(every) focus sessions until a long break"

        switch (e.phase, e.isOvertime) {
        case (.idle, _):
            // No timer running is self-evident; only show today's progress, if any.
            let st = log.todayStats()
            titleLabel.stringValue = st.focusSeconds >= 60
                ? "Today · \(st.focusSessions) done · \(StatusController.duration(st.focusSeconds))" : ""
            titleLabel.textColor = .secondaryLabelColor
        case (_, true):
            titleLabel.stringValue = "\(e.phase.title) · Done"
            titleLabel.textColor = readable(e.phase.overtimeColor)
            timeLabel.stringValue = "+" + StatusController.clock(e.overtime)
            timeLabel.textColor = readable(e.phase.overtimeColor)
            subLabel.stringValue = ""
        case (_, false):
            titleLabel.stringValue = e.phase.title
            titleLabel.textColor = readable(e.phase.progressColor(e.progress))
            timeLabel.stringValue = StatusController.clock(e.remaining.rounded(.up))
            timeLabel.textColor = .labelColor
            subLabel.stringValue = "ends \(Self.timeFormat.string(from: Date().addingTimeInterval(e.remaining)))"
        }

        // Buttons / size: only when the set of actions (or idle-ness) changes.
        let isCompact = e.phase == .idle
        let next = e.actions
        let sig = next.map { "\($0.tabTitle)|\($0.primary)" }.joined(separator: ",") + "|\(isCompact)"
        if sig != actionsSignature {
            actionsSignature = sig
            actions = next
            compact = isCompact
            timeLabel.isHidden = isCompact
            subLabel.isHidden = isCompact
            armedIndex = nil
            disarmWork?.cancel()
            rebuildButtons()
            applyFrame()
        }
    }

    private static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = DateFormatter.dateFormat(fromTemplate: "j:mm", options: 0, locale: .current)
        return f
    }()

    // MARK: Dev: render the card offscreen (`--snapshot-tab <dir>`), for checking layout.

    func snapshot(to url: URL, appearance: NSAppearance?) {
        isOpen = true
        actionsSignature = ""
        root.appearance = appearance
        refresh()
        root.layoutSubtreeIfNeeded()
        guard let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { return }
        root.cacheDisplay(in: root.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        isOpen = false
    }

    // MARK: Buttons

    /// Full labels ("Focus 25m") when they fit, short ones ("Focus") otherwise.
    private var useShortTitles = false

    private func title(for a: SessionAction) -> String { useShortTitles ? a.shortTitle : a.tabTitle }

    private func rebuildButtons() {
        buttonRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for i in actions.indices {
            let b = PillButton()
            b.handler = { [weak self] in self?.tapped(i) }
            buttonRow.addArrangedSubview(b)
            b.heightAnchor.constraint(equalToConstant: PillButton.height).isActive = true
        }

        // Size the card so equal-width buttons fit their labels; fall back to short labels.
        func needed(short: Bool) -> CGFloat {
            useShortTitles = short
            styleButtons()
            let widest = buttonRow.arrangedSubviews.compactMap { ($0 as? PillButton)?.fittingWidth }.max() ?? 0
            let n = CGFloat(actions.count)
            return widest * n + M.buttonGap * (n - 1) + 2 * M.pad
        }
        // Keep one stable width across states: at least what the 3-button idle row needs.
        var width = max(needed(short: false), idleRowWidth(short: false))
        if width > M.maxWidth { width = max(needed(short: true), idleRowWidth(short: true)) }
        cardWidth = min(M.maxWidth, width)
    }

    /// Width of the widest row (idle: Focus / Break / Long), so the card doesn't resize between states.
    private func idleRowWidth(short: Bool) -> CGFloat {
        let st = Settings.shared
        let titles = short ? ["Focus", "Break", "Long"]
            : ["Focus \(st.workMinutes)m", "Break \(st.shortBreakMinutes)m", "Long \(st.longBreakMinutes)m"]
        let probe = PillButton()
        let widest = titles.map { probe.configure(title: $0, kind: .secondary); return probe.fittingWidth }.max() ?? 0
        return widest * 3 + M.buttonGap * 2 + 2 * M.pad
    }

    private func styleButtons() {
        for (i, view) in buttonRow.arrangedSubviews.enumerated() {
            guard let b = view as? PillButton, i < actions.count else { continue }
            let a = actions[i]
            if armedIndex == i {
                b.configure(title: "Confirm", kind: .armed)
            } else {
                b.configure(title: title(for: a), kind: a.primary ? .primary(a.tint) : .secondary)
            }
        }
    }

    private func tapped(_ i: Int) {
        guard i < actions.count else { return }
        let a = actions[i]
        if a.needsConfirm && armedIndex != i {
            // First click arms it; a second click within 3s confirms.
            armedIndex = i
            styleButtons()
            disarmWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.disarm() }
            disarmWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
            return
        }
        disarm()
        a.run()
    }

    private func disarm() {
        disarmWork?.cancel()
        disarmWork = nil
        guard armedIndex != nil else { return }
        armedIndex = nil
        styleButtons()
    }
}
