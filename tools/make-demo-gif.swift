// Renders assets/demo.gif: a close-up of a MacBook menu bar with Notchodoro's ring around the notch.
// Screenshots can't show the hardware notch, so the scene is drawn: same geometry and colours as the app
// (Classic theme). Needs ffmpeg for the final GIF.
//
//   swiftc -O tools/make-demo-gif.swift -o /tmp/make-demo-gif && /tmp/make-demo-gif assets/demo.gif
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "assets/demo.gif"
let fps = 20.0
let scale: CGFloat = 2               // points → pixels
let W: CGFloat = 620, H: CGFloat = 180 // scene in points (top of a 14" screen, centred on the notch)
let menuH: CGFloat = 37
let notchW: CGFloat = 186, notchR: CGFloat = 9
let ringW: CGFloat = 5, glow: CGFloat = 9

// Classic theme
func hex(_ s: String) -> NSColor {
    let v = UInt32(s.dropFirst(), radix: 16)!
    return NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
}
let focusC = hex("#FF5440"), doneC = hex("#33FF54"), overC = hex("#DB4DFF"), breakC = hex("#38C3FF"), idleC = hex("#9E9E9E")

func hueBlend(_ a: NSColor, _ b: NSColor, _ t: CGFloat) -> NSColor {
    let x = a.usingColorSpace(.deviceRGB)!, y = b.usingColorSpace(.deviceRGB)!
    var dh = y.hueComponent - x.hueComponent
    if dh > 0.5 { dh -= 1 } else if dh < -0.5 { dh += 1 }
    var h = x.hueComponent + dh * t
    if h < 0 { h += 1 } else if h >= 1 { h -= 1 }
    return NSColor(hue: h, saturation: x.saturationComponent + (y.saturationComponent - x.saturationComponent) * t,
                   brightness: x.brightnessComponent + (y.brightnessComponent - x.brightnessComponent) * t, alpha: 1)
}
func ease(_ t: CGFloat) -> CGFloat { let c = min(1, max(0, t)); return c * c * (3 - 2 * c) }

// Timeline (seconds)
let tFillEnd = 3.6, tCursorIn = 4.3, tCard = 4.9, tClick = 7.0, tEnd = 8.2
let total = tEnd

// Geometry (top-left origin; context is flipped)
let notch = CGRect(x: (W - notchW) / 2, y: 0, width: notchW, height: menuH)
func ringPath() -> (CGPath, CGFloat) {
    let off = ringW / 2, r = notchR + off
    let l = notch.minX - off, rgt = notch.maxX + off, b = notch.maxY + off
    let p = CGMutablePath()
    p.move(to: CGPoint(x: l, y: -10))
    p.addArc(tangent1End: CGPoint(x: l, y: b), tangent2End: CGPoint(x: rgt, y: b), radius: r)
    p.addArc(tangent1End: CGPoint(x: rgt, y: b), tangent2End: CGPoint(x: rgt, y: -10), radius: r)
    p.addLine(to: CGPoint(x: rgt, y: -10))
    let len = 2 * (b + 10 - r) + (rgt - l - 2 * r) + .pi * r
    return (p, len)
}
let (ring, ringLen) = ringPath()

func text(_ s: String, _ at: CGPoint, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .white,
          mono: Bool = false, align: NSTextAlignment = .left, width: CGFloat = 0) {
    let font = mono ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
    let para = NSMutableParagraphStyle(); para.alignment = align
    let a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: para]
    let str = NSAttributedString(string: s, attributes: a)
    if width > 0 { str.draw(in: CGRect(x: at.x, y: at.y, width: width, height: size * 1.4)) } else { str.draw(at: at) }
}

func symbol(_ name: String, _ rect: CGRect, color: NSColor = .white) {
    guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: rect.height, weight: .medium)) else { return }
    let tinted = NSImage(size: img.size, flipped: false) { r in
        img.draw(in: r); color.set(); r.fill(using: .sourceAtop); return true
    }
    let s = min(rect.width / tinted.size.width, rect.height / tinted.size.height)
    let w = tinted.size.width * s, h = tinted.size.height * s
    tinted.draw(in: CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h),
                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}

func pill(_ ctx: CGContext, _ r: CGRect, fill: NSColor, label: String, textColor: NSColor) {
    ctx.addPath(CGPath(roundedRect: r, cornerWidth: r.height / 2, cornerHeight: r.height / 2, transform: nil))
    ctx.setFillColor(fill.cgColor); ctx.fillPath()
    text(label, CGPoint(x: r.minX, y: r.minY + (r.height - 12 * 1.25) / 2), size: 11, weight: .medium, color: textColor,
         align: .center, width: r.width)
}

func frame(_ t: Double) -> CGImage {
    let pw = Int(W * scale), ph = Int(H * scale)
    let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(ph)); ctx.scaleBy(x: scale, y: -scale) // flipped, in points
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)

    // Wallpaper
    let wall = CGGradient(colorsSpace: nil, colors: [hex("#1E2A5A").cgColor, hex("#3B2F6B").cgColor, hex("#0F4C5C").cgColor] as CFArray,
                          locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(wall, start: .zero, end: CGPoint(x: W, y: H), options: [])
    for (c, x, y, r) in [("#7A5CFF", 90.0, 150.0, 120.0), ("#00B3A4", 380.0, 120.0, 110.0)] {
        let g = CGGradient(colorsSpace: nil, colors: [hex(c).withAlphaComponent(0.45).cgColor, hex(c).withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(g, startCenter: CGPoint(x: x, y: y), startRadius: 0, endCenter: CGPoint(x: x, y: y), endRadius: r, options: [])
    }

    // Menu bar
    ctx.setFillColor(NSColor.black.withAlphaComponent(0.28).cgColor); ctx.fill(CGRect(x: 0, y: 0, width: W, height: menuH))
    symbol("apple.logo", CGRect(x: 10, y: 11, width: 14, height: 15))
    text("Finder", CGPoint(x: 34, y: 10), size: 13, weight: .bold)
    text("File   Edit   View", CGPoint(x: 84, y: 10), size: 13)
    symbol("wifi", CGRect(x: W - 152, y: 12, width: 16, height: 13))
    symbol("battery.75percent", CGRect(x: W - 128, y: 12, width: 24, height: 12))
    text("Fri 3:56 PM", CGPoint(x: W - 96, y: 10), size: 13, weight: .medium)

    // State
    let cycle = t
    var progress: CGFloat = 0, color = idleC, trackTint = idleC
    var overtime: CGFloat = 0 // 0…1 fade of the overtime look
    var fadeOut: CGFloat = 0   // end-of-loop fade back to idle
    if cycle < tFillEnd {
        progress = ease(CGFloat(cycle / tFillEnd) * 1.02)
        color = hueBlend(focusC, doneC, progress); trackTint = focusC
    } else {
        progress = 1; trackTint = focusC
        overtime = ease(CGFloat((cycle - tFillEnd) / 0.5))
        color = hueBlend(doneC, overC, overtime)
    }
    if cycle > tClick {
        fadeOut = ease(CGFloat((cycle - tClick) / 0.9))
        // clicked "Break 5m": ring restarts as a short break, then the loop fades to the start
        color = hueBlend(overC, breakC, fadeOut); trackTint = breakC
        progress = 1 - fadeOut
        overtime *= (1 - fadeOut)
    }

    // Screen-edge glow (Maximal alert) while in overtime
    if overtime > 0.01 {
        let a = 0.75 * overtime
        let d: CGFloat = 26
        for (rect, s, e) in [(CGRect(x: 0, y: H - d, width: W, height: d), CGPoint(x: 0, y: H), CGPoint(x: 0, y: H - d)),
                             (CGRect(x: 0, y: 0, width: d, height: H), CGPoint(x: 0, y: 0), CGPoint(x: d, y: 0)),
                             (CGRect(x: W - d, y: 0, width: d, height: H), CGPoint(x: W, y: 0), CGPoint(x: W - d, y: 0))] {
            let g = CGGradient(colorsSpace: nil, colors: [overC.withAlphaComponent(a).cgColor, overC.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
            ctx.saveGState(); ctx.clip(to: rect); ctx.drawLinearGradient(g, start: s, end: e, options: []); ctx.restoreGState()
        }
    }

    // Ring: track, then the filled part with glow
    ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.setLineWidth(ringW)
    ctx.addPath(ring)
    ctx.setStrokeColor((trackTint.blended(withFraction: 0.35, of: .white) ?? trackTint).withAlphaComponent(0.28).cgColor)
    ctx.strokePath()
    if progress > 0.003 {
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: glow * 2 * scale / 2, color: color.cgColor)
        ctx.setLineDash(phase: 0, lengths: [ringLen * progress, ringLen * 2])
        ctx.addPath(ring); ctx.setStrokeColor(color.cgColor); ctx.strokePath()
        ctx.restoreGState()
    }

    // The notch
    let np = CGMutablePath()
    np.move(to: CGPoint(x: notch.minX, y: -1))
    np.addArc(tangent1End: CGPoint(x: notch.minX, y: notch.maxY), tangent2End: CGPoint(x: notch.maxX, y: notch.maxY), radius: notchR)
    np.addArc(tangent1End: CGPoint(x: notch.maxX, y: notch.maxY), tangent2End: CGPoint(x: notch.maxX, y: -1), radius: notchR)
    np.addLine(to: CGPoint(x: notch.maxX, y: -1)); np.closeSubpath()
    ctx.addPath(np); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()

    // Hover card
    let cardA = cycle < tCard ? 0 : cycle < tClick ? ease(CGFloat((cycle - tCard) / 0.25)) : 1 - ease(CGFloat((cycle - tClick) / 0.25))
    if cardA > 0.01 {
        ctx.saveGState(); ctx.setAlpha(cardA)
        let card = CGRect(x: (W - 250) / 2, y: notch.maxY + ringW + 8, width: 250, height: 104)
        ctx.setShadow(offset: CGSize(width: 0, height: 4), blur: 18, color: NSColor.black.withAlphaComponent(0.4).cgColor)
        ctx.addPath(CGPath(roundedRect: card, cornerWidth: 20, cornerHeight: 20, transform: nil))
        ctx.setFillColor(hex("#1C1C22").withAlphaComponent(0.88).cgColor); ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.addPath(CGPath(roundedRect: card.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 20, cornerHeight: 20, transform: nil))
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.12).cgColor); ctx.setLineWidth(1); ctx.strokePath()
        let secs = Int(max(0, cycle - tFillEnd) * 6) // sped up
        text("Focus · Done", CGPoint(x: card.minX + 16, y: card.minY + 12), size: 11, weight: .semibold, color: overC)
        text("●●○○", CGPoint(x: card.maxX - 60, y: card.minY + 13), size: 9, color: NSColor.white.withAlphaComponent(0.45))
        text(String(format: "+%02d:%02d", secs / 60, secs % 60), CGPoint(x: card.minX + 15, y: card.minY + 28), size: 26,
             weight: .medium, color: overC, mono: true)
        let bw: CGFloat = (card.width - 32 - 16) / 3, by = card.maxY - 14 - 28
        let pressed = cycle > tClick - 0.25 && cycle < tClick + 0.05
        pill(ctx, CGRect(x: card.minX + 16, y: by, width: bw, height: 28),
             fill: (pressed ? hex("#1F9FD8") : hex("#2EAEE6")), label: "Break 5m", textColor: .white)
        pill(ctx, CGRect(x: card.minX + 16 + bw + 8, y: by, width: bw, height: 28), fill: NSColor.white.withAlphaComponent(0.1),
             label: "Long 15m", textColor: .white)
        pill(ctx, CGRect(x: card.minX + 16 + 2 * (bw + 8), y: by, width: bw, height: 28), fill: NSColor.white.withAlphaComponent(0.1),
             label: "Stop", textColor: .white)
        ctx.restoreGState()
    }

    // Cursor: glides to the notch, then down to "Break 5m"
    if cycle > tCursorIn - 0.6 && cycle < tClick + 0.6 {
        let p0 = CGPoint(x: W - 70, y: H - 20), p1 = CGPoint(x: W / 2 + 20, y: 20)
        let p2 = CGPoint(x: (W - 250) / 2 + 16 + 30, y: notch.maxY + ringW + 8 + 104 - 30)
        var p: CGPoint
        if cycle < tCard { let k = ease(CGFloat((cycle - (tCursorIn - 0.6)) / 0.9)); p = CGPoint(x: p0.x + (p1.x - p0.x) * k, y: p0.y + (p1.y - p0.y) * k) }
        else { let k = ease(CGFloat((cycle - (tClick - 1.1)) / 0.8)); p = CGPoint(x: p1.x + (p2.x - p1.x) * k, y: p1.y + (p2.y - p1.y) * k) }
        let a = cycle > tClick + 0.2 ? 1 - ease(CGFloat((cycle - tClick - 0.2) / 0.4)) : ease(CGFloat((cycle - (tCursorIn - 0.6)) / 0.2))
        // macOS-style arrow (the system cursor image isn't available outside an app)
        let arrow = CGMutablePath()
        let pts: [(CGFloat, CGFloat)] = [(0, 0), (0, 17), (4.2, 13.2), (7, 19.5), (9.6, 18.4), (6.9, 12.3), (12.2, 12.3)]
        arrow.move(to: CGPoint(x: p.x + pts[0].0, y: p.y + pts[0].1))
        for q in pts.dropFirst() { arrow.addLine(to: CGPoint(x: p.x + q.0, y: p.y + q.1)) }
        arrow.closeSubpath()
        ctx.saveGState(); ctx.setAlpha(a)
        ctx.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 3, color: NSColor.black.withAlphaComponent(0.4).cgColor)
        ctx.addPath(arrow); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.addPath(arrow); ctx.setStrokeColor(NSColor.white.cgColor); ctx.setLineWidth(1.4); ctx.setLineJoin(.round); ctx.strokePath()
        ctx.restoreGState()
    }

    NSGraphicsContext.current = nil
    return ctx.makeImage()!
}

// Render frames → PNGs → GIF (ffmpeg palette for clean gradients)
let dir = FileManager.default.temporaryDirectory.appendingPathComponent("notchodoro-gif-\(getpid())")
try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
let n = Int(total * fps)
for i in 0..<n {
    let img = frame(Double(i) / fps)
    let rep = NSBitmapImageRep(cgImage: img)
    try! rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(String(format: "f%04d.png", i)))
}
let ff = Process()
ff.executableURL = URL(fileURLWithPath: "/usr/bin/env")
ff.arguments = ["ffmpeg", "-loglevel", "error", "-y", "-framerate", "\(Int(fps))", "-i", dir.appendingPathComponent("f%04d.png").path,
                "-vf", "scale=\(Int(W * 1.5)):-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=192:stats_mode=full[p];[b][p]paletteuse=dither=sierra2_4a",
                "-loop", "0", out]
try! ff.run(); ff.waitUntilExit()
try? FileManager.default.removeItem(at: dir)
print("wrote \(out) (\(n) frames)")
