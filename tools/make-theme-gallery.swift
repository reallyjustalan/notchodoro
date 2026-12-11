// Renders assets/themes.png: every theme in themes/ as a little notch + ring card.
// Uses the app's own Theme code (colours, blend, ring settings), so it matches what the app draws.
// Run via tools/make-theme-gallery.sh (compiles this together with the model sources).
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let out = root.appendingPathComponent("assets/themes.png")

MainActor.assumeIsolated {
    let files = (try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("themes"), includingPropertiesForKeys: nil)) ?? []
    var themes = files.filter { $0.pathExtension == Theme.fileExtension }
        .compactMap { try? JSONDecoder().decode(Theme.self, from: Data(contentsOf: $0)) }
    let order = Theme.builtIns.map(\.name)
    themes.sort { (order.firstIndex(of: $0.name) ?? 999, $0.name) < (order.firstIndex(of: $1.name) ?? 999, $1.name) }

    let cols = 4, cardW: CGFloat = 230, cardH: CGFloat = 128, gap: CGFloat = 16, scale: CGFloat = 2
    let rows = (themes.count + cols - 1) / cols
    let W = CGFloat(cols) * cardW + CGFloat(cols + 1) * gap, H = CGFloat(rows) * cardH + CGFloat(rows + 1) * gap

    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: W, height: H)
    NSGraphicsContext.saveGraphicsState()
    let gc = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = gc
    let ctx = gc.cgContext
    ctx.translateBy(x: 0, y: H); ctx.scaleBy(x: 1, y: -1) // top-left origin
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)

    for (i, t) in themes.enumerated() {
        let x = gap + CGFloat(i % cols) * (cardW + gap), y = gap + CGFloat(i / cols) * (cardH + gap)
        let card = CGRect(x: x, y: y, width: cardW, height: cardH)
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: card, cornerWidth: 18, cornerHeight: 18, transform: nil))
        ctx.clip()
        ctx.setFillColor(NSColor(srgbRed: 0.09, green: 0.09, blue: 0.11, alpha: 1).cgColor); ctx.fill(card)
        // menu bar strip
        let barH: CGFloat = 26
        ctx.setFillColor(NSColor(white: 1, alpha: 0.07).cgColor); ctx.fill(CGRect(x: x, y: y, width: cardW, height: barH))

        // ring around a notch, 60% through a focus session
        let nW: CGFloat = 96, nR: CGFloat = 7, w = CGFloat(t.ringWidth) * 0.85
        let notch = CGRect(x: x + (cardW - nW) / 2, y: y, width: nW, height: barH)
        let off = w / 2, r = nR + off
        let l = notch.minX - off, rr = notch.maxX + off, b = notch.maxY + off
        let ring = CGMutablePath()
        ring.move(to: CGPoint(x: l, y: y - 10))
        ring.addArc(tangent1End: CGPoint(x: l, y: b), tangent2End: CGPoint(x: rr, y: b), radius: r)
        ring.addArc(tangent1End: CGPoint(x: rr, y: b), tangent2End: CGPoint(x: rr, y: y - 10), radius: r)
        ring.addLine(to: CGPoint(x: rr, y: y - 10))
        let length = 2 * (b - y + 10 - r) + (rr - l - 2 * r) + .pi * r
        let progress = 0.6
        let base = t.color(.work)
        let track = (base.blended(withFraction: 0.2, of: .white) ?? base).withAlphaComponent(CGFloat(t.trackOpacity))
        ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.setLineWidth(w)
        ctx.addPath(ring); ctx.setStrokeColor(track.cgColor); ctx.strokePath()
        let c = t.progressColor(.work, progress)
        ctx.saveGState()
        if t.glow > 0 { ctx.setShadow(offset: .zero, blur: CGFloat(t.glow) * 0.9, color: c.cgColor) }
        ctx.setLineDash(phase: 0, lengths: [length * CGFloat(progress), length * 2])
        ctx.addPath(ring); ctx.setStrokeColor(c.cgColor); ctx.strokePath()
        ctx.restoreGState()
        let np = CGMutablePath()
        np.move(to: CGPoint(x: notch.minX, y: y - 1))
        np.addArc(tangent1End: CGPoint(x: notch.minX, y: notch.maxY), tangent2End: CGPoint(x: notch.maxX, y: notch.maxY), radius: nR)
        np.addArc(tangent1End: CGPoint(x: notch.maxX, y: notch.maxY), tangent2End: CGPoint(x: notch.maxX, y: y - 1), radius: nR)
        np.addLine(to: CGPoint(x: notch.maxX, y: y - 1)); np.closeSubpath()
        ctx.addPath(np); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()

        // the ring's journey: focus → finished, then overtime
        let stripY = y + 54, stripX = x + 16, stripW = cardW - 32 - 26
        for k in 0..<60 {
            let p = Double(k) / 59
            ctx.setFillColor(t.progressColor(.work, p).cgColor)
            ctx.fill(CGRect(x: stripX + stripW * CGFloat(k) / 60, y: stripY, width: stripW / 60 + 0.5, height: 6))
        }
        ctx.setFillColor(t.overtime.nsColor.cgColor)
        ctx.addPath(CGPath(roundedRect: CGRect(x: stripX + stripW + 6, y: stripY, width: 20, height: 6), cornerWidth: 3, cornerHeight: 3, transform: nil))
        ctx.fillPath()

        // name + palette dots
        NSAttributedString(string: t.name, attributes: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white])
            .draw(at: CGPoint(x: x + 16, y: y + 70))
        let sub = Theme.classics.contains { $0.name == t.name } ? "Classic palette"
            : Theme.originals.contains { $0.name == t.name } ? "Notchodoro"
            : t.author.isEmpty ? "Community" : "by \(t.author)"
        NSAttributedString(string: sub, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor(white: 1, alpha: 0.5)])
            .draw(at: CGPoint(x: x + 16, y: y + 92))
        for (k, hex) in [t.focus, t.shortBreak, t.longBreak, t.done, t.overtime].enumerated() {
            ctx.setFillColor(hex.nsColor.cgColor)
            ctx.fillEllipse(in: CGRect(x: x + cardW - 16 - 11 - CGFloat(4 - k) * 14, y: y + 94, width: 11, height: 11))
        }
        ctx.restoreGState()
    }
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: out)
    print("wrote \(out.path) (\(themes.count) themes)")
}
