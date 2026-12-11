import AppKit

// Two independent kinds of profile, kept deliberately separate:
//   • Timer presets — HOW LONG: focus / break lengths. Never affect looks.
//   • Themes        — HOW IT LOOKS: colours, ring, and how loudly "time's up" is shown. Never affect timing.
// Whichever one is selected is the one in use (no separate "active" vs "editing" state).

// MARK: - Colour stored as "#RRGGBB"

struct HexColor: Codable, Hashable {
    var hex: String

    init(_ hex: String) { self.hex = hex.uppercased() }

    init(_ color: NSColor) {
        let c = color.usingColorSpace(.sRGB) ?? color
        let r = Int((c.redComponent * 255).rounded()), g = Int((c.greenComponent * 255).rounded()),
            b = Int((c.blueComponent * 255).rounded())
        hex = String(format: "#%02X%02X%02X", max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b)))
    }

    var nsColor: NSColor {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return .gray }
        return NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                       blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    /// Accepts "#RRGGBB", "RRGGBB" or "#RGB"; nil if invalid.
    static func parse(_ raw: String) -> HexColor? {
        var s = raw.trimmingCharacters(in: .whitespaces).uppercased()
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6, UInt32(s, radix: 16) != nil else { return nil }
        return HexColor("#" + s)
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        hex = HexColor.parse(raw)?.hex ?? "#808080"
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(hex)
    }
}

// MARK: - Timer presets

struct TimerPreset: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var focus: Int
    var shortBreak: Int
    var longBreak: Int
    var longBreakEvery: Int

    /// e.g. "25 · 5 · 15 min"
    var summary: String { "\(focus) · \(shortBreak) · \(longBreak) min" }

    static let builtIns: [TimerPreset] = [
        TimerPreset(name: "Classic", focus: 25, shortBreak: 5, longBreak: 15, longBreakEvery: 4),
        TimerPreset(name: "Deep Work", focus: 50, shortBreak: 10, longBreak: 30, longBreakEvery: 3),
        TimerPreset(name: "Sprint", focus: 15, shortBreak: 3, longBreak: 10, longBreakEvery: 4),
    ]

    static let limits = (focus: 1...240, shortBreak: 1...60, longBreak: 1...120, every: 1...12)

    func clamped() -> TimerPreset {
        var p = self
        p.focus = min(max(focus, Self.limits.focus.lowerBound), Self.limits.focus.upperBound)
        p.shortBreak = min(max(shortBreak, Self.limits.shortBreak.lowerBound), Self.limits.shortBreak.upperBound)
        p.longBreak = min(max(longBreak, Self.limits.longBreak.lowerBound), Self.limits.longBreak.upperBound)
        p.longBreakEvery = min(max(longBreakEvery, Self.limits.every.lowerBound), Self.limits.every.upperBound)
        return p
    }
}

// MARK: - Alerts

/// What the screen edges do when time's up.
enum EdgeMode: String, Codable, CaseIterable, Identifiable {
    case off     // nothing
    case brief   // fade in, hold a few seconds, fade out
    case steady  // fade in and stay lit until you act
    case pulse   // pulse until you act
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return "Off"
        case .brief: return "Brief glow"
        case .steady: return "Stay lit"
        case .pulse: return "Pulse"
        }
    }
}

/// Sound for one alert. `general` follows Settings → General; Muted there silences everything.
enum AlertSound: String, Codable, CaseIterable, Identifiable {
    case general = "default", off, soft, loud
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: return "Default"
        case .off: return "Off"
        case .soft: return "Soft"
        case .loud: return "Loud"
        }
    }
}

/// Exactly what happens when a timer ends. Set separately for the end of focus and of breaks.
struct AlertConfig: Codable, Hashable {
    var ringEase = 0.0        // seconds for the ring to ease into the overtime colour (0 = instant), 0–300
    var edges = EdgeMode.brief
    var fadeIn = 0.6          // seconds for the edge glow to appear, 0.2–120
    var brightness = 1.0      // edge glow level it settles at, 0.1–1
    var pulseEvery = 1.4      // seconds per pulse, 0.6–4
    var sound = AlertSound.general     // volume
    var soundName: String? = nil       // which sound; nil = default (Glass for focus, Hero for breaks)
    var soundRepeat = SoundRepeat.once

    static let limits = (ringEase: 0.0...300.0, fadeIn: 0.2...120.0, brightness: 0.1...1.0, pulseEvery: 0.6...4.0)

    func clamped() -> AlertConfig {
        var c = self
        c.ringEase = min(max(ringEase, Self.limits.ringEase.lowerBound), Self.limits.ringEase.upperBound)
        c.fadeIn = min(max(fadeIn, Self.limits.fadeIn.lowerBound), Self.limits.fadeIn.upperBound)
        c.brightness = min(max(brightness, Self.limits.brightness.lowerBound), Self.limits.brightness.upperBound)
        c.pulseEvery = min(max(pulseEvery, Self.limits.pulseEvery.lowerBound), Self.limits.pulseEvery.upperBound)
        return c
    }

    /// Only the settings that matter for the chosen edge mode (for comparing against presets).
    private var essence: [String] {
        // The sound's name isn't part of a preset (pick any sound with any preset); its volume and repeat are.
        var e = ["\(Int(ringEase.rounded()))", edges.rawValue, sound.rawValue, soundRepeat.rawValue]
        if edges != .off { e += [String(format: "%.1f", fadeIn), String(format: "%.2f", brightness)] }
        if edges == .pulse { e.append(String(format: "%.1f", pulseEvery)) }
        return e
    }

    /// The named preset these settings match, if any.
    var preset: AlertStyle? { AlertStyle.allCases.first { $0.config.essence == essence } }
    var title: String { preset?.title ?? "Custom" }

    // File keys
    private enum K: String, CodingKey {
        case ringEase = "ring_ease", edges, fadeIn = "fade_in", brightness, pulseEvery = "pulse_every", sound
        case soundName = "sound_name", soundRepeat = "repeat"
    }

    init(ringEase: Double = 0, edges: EdgeMode = .brief, fadeIn: Double = 0.6, brightness: Double = 1,
         pulseEvery: Double = 1.4, sound: AlertSound = .general, soundName: String? = nil, soundRepeat: SoundRepeat = .once) {
        (self.ringEase, self.edges, self.fadeIn, self.brightness, self.pulseEvery, self.sound, self.soundName, self.soundRepeat)
            = (ringEase, edges, fadeIn, brightness, pulseEvery, sound, soundName, soundRepeat)
    }

    /// Accepts a preset name ("gentle") or an object with any subset of the fields.
    init(from decoder: Decoder) throws {
        if let name = try? decoder.singleValueContainer().decode(String.self) {
            self = (AlertStyle(rawValue: name.lowercased()) ?? .standard).config
            return
        }
        var c = AlertStyle.standard.config
        let k = try decoder.container(keyedBy: K.self)
        c.ringEase = (try? k.decodeIfPresent(Double.self, forKey: .ringEase)) ?? c.ringEase
        c.edges = (try? k.decodeIfPresent(String.self, forKey: .edges)).flatMap { EdgeMode(rawValue: $0.lowercased()) } ?? c.edges
        c.fadeIn = (try? k.decodeIfPresent(Double.self, forKey: .fadeIn)) ?? c.fadeIn
        c.brightness = (try? k.decodeIfPresent(Double.self, forKey: .brightness)) ?? c.brightness
        c.pulseEvery = (try? k.decodeIfPresent(Double.self, forKey: .pulseEvery)) ?? c.pulseEvery
        c.sound = (try? k.decodeIfPresent(String.self, forKey: .sound)).flatMap { AlertSound(rawValue: $0.lowercased()) } ?? c.sound
        if let name = (try? k.decodeIfPresent(String.self, forKey: .soundName)) ?? nil {
            let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
            c.soundName = trimmed.isEmpty ? nil : trimmed
        }
        if let rep = (try? k.decodeIfPresent(String.self, forKey: .soundRepeat)).flatMap({ SoundRepeat(rawValue: $0.lowercased()) }) {
            c.soundRepeat = rep
        } else {
            // Saved before "repeat" existed: take it from the preset the rest matches, so it isn't shown as Custom.
            for style in AlertStyle.allCases {
                var probe = c
                probe.soundRepeat = style.config.soundRepeat
                if probe.preset == style { c.soundRepeat = probe.soundRepeat; break }
            }
        }
        self = c.clamped()
    }

    func encode(to encoder: Encoder) throws {
        var k = encoder.container(keyedBy: K.self)
        try k.encode(ringEase, forKey: .ringEase)
        try k.encode(edges.rawValue, forKey: .edges)
        try k.encode(fadeIn, forKey: .fadeIn)
        try k.encode(brightness, forKey: .brightness)
        try k.encode(pulseEvery, forKey: .pulseEvery)
        try k.encode(sound.rawValue, forKey: .sound)
        try k.encodeIfPresent(soundName, forKey: .soundName)
        try k.encode(soundRepeat.rawValue, forKey: .soundRepeat)
    }
}

/// Named alert presets, from quietest to loudest. Picking one fills in an AlertConfig.
enum AlertStyle: String, CaseIterable, Identifiable {
    case minimal, gentle, standard, maximal, flashing
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var config: AlertConfig {
        switch self {
        case .minimal: return AlertConfig(edges: .off)
        case .gentle: return AlertConfig(ringEase: 60, edges: .steady, fadeIn: 45, brightness: 0.4, sound: .soft)
        case .standard: return AlertConfig(edges: .brief, fadeIn: 0.6, brightness: 1)
        case .maximal: return AlertConfig(edges: .steady, fadeIn: 0.8, brightness: 0.7, soundRepeat: .three)
        case .flashing: return AlertConfig(edges: .pulse, fadeIn: 0.3, brightness: 1, pulseEvery: 1.4, soundRepeat: .untilAct)
        }
    }
}

// MARK: - Themes

/// How the ring's colour travels from the phase colour to "finished".
enum RingBlend: String, Codable, CaseIterable, Identifiable {
    case hue     // around the colour wheel (red → orange → yellow → green)
    case direct  // straight between the two colours (stays within a palette)
    var id: String { rawValue }
    var title: String { self == .hue ? "Rainbow" : "Direct" }
}

/// A theme: how Notchodoro looks and alerts. Never affects timing.
/// Its JSON form is also the shareable `.notchodoro-theme` file format (see themes/README.md).
struct Theme: Identifiable, Hashable {
    var id = UUID()
    var name: String
    var author = ""
    // Colours
    var focus: HexColor       // ring colour at the start of focus
    var shortBreak: HexColor
    var longBreak: HexColor
    var done: HexColor        // "finished": the ring shifts towards this as it fills; also break overtime
    var overtime: HexColor    // focus overtime
    var idle: HexColor
    // Ring
    var ringWidth: Double     // 1–12 pt
    var glow: Double          // 0–24 pt
    var trackOpacity = 0.25   // unfilled part of the ring, 0–1 (dim, so progress is easy to read)
    var blend = RingBlend.hue
    // Alerts
    var focusAlert: AlertConfig
    var breakAlert: AlertConfig
    var edgeSize = 1.0        // screen-edge glow depth multiplier, 0.5–2
    var edgeStrength = 0.9    // screen-edge glow colour intensity, 0.2–1
    // Hover card
    var tabBackground: String // clear | glass | frosted

    func alert(for phase: Phase) -> AlertConfig { phase == .work ? focusAlert : breakAlert }

    func color(_ phase: Phase) -> NSColor {
        switch phase {
        case .idle: return idle.nsColor
        case .work: return focus.nsColor
        case .shortBreak: return shortBreak.nsColor
        case .longBreak: return longBreak.nsColor
        }
    }

    /// Shifts from the phase colour to `done` as the ring fills (shortest way round the colour wheel).
    func progressColor(_ phase: Phase, _ progress: Double) -> NSColor {
        guard phase != .idle else { return idle.nsColor }
        return mix(color(phase), done.nsColor, CGFloat(min(max(progress, 0), 1)))
    }

    /// Blends two colours the way this theme wants (rainbow or direct).
    func mix(_ a: NSColor, _ b: NSColor, _ t: CGFloat) -> NSColor {
        blend == .hue ? Self.blend(a, b, t) : Self.oklabMix(a, b, t)
    }

    /// Colour once the planned time has passed: focus → `overtime`, breaks stay at `done`.
    func overtimeColor(_ phase: Phase) -> NSColor {
        phase == .work ? overtime.nsColor : done.nsColor
    }

    /// Overtime colour `elapsed` seconds in, honouring the alert's ring ease.
    func overtimeColor(_ phase: Phase, after elapsed: TimeInterval) -> NSColor {
        let ease = alert(for: phase).ringEase
        guard ease > 0 else { return overtimeColor(phase) }
        return mix(done.nsColor, overtimeColor(phase), CGFloat(min(1, max(0, elapsed / ease))))
    }

    func clamped() -> Theme {
        var t = self
        t.name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        if t.name.isEmpty { t.name = "Untitled" }
        t.author = String(author.prefix(60))
        t.ringWidth = min(max(ringWidth, 1), 12)
        t.glow = min(max(glow, 0), 24)
        t.trackOpacity = min(max(trackOpacity, 0), 1)
        t.edgeSize = min(max(edgeSize, 0.5), 2)
        t.edgeStrength = min(max(edgeStrength, 0.2), 1)
        t.focusAlert = focusAlert.clamped()
        t.breakAlert = breakAlert.clamped()
        if !["clear", "glass", "frosted"].contains(t.tabBackground) { t.tabBackground = "clear" }
        return t
    }

    static func blend(_ a: NSColor, _ b: NSColor, _ t: CGFloat) -> NSColor {
        let x = a.usingColorSpace(.deviceRGB) ?? a, y = b.usingColorSpace(.deviceRGB) ?? b
        var h1 = x.hueComponent, h2 = y.hueComponent
        // Low-saturation colours have no meaningful hue; borrow the other one so greys don't swing through the rainbow.
        if x.saturationComponent < 0.05 { h1 = h2 }
        if y.saturationComponent < 0.05 { h2 = h1 }
        var dh = h2 - h1
        if dh > 0.5 { dh -= 1 } else if dh < -0.5 { dh += 1 }
        var h = h1 + dh * t
        if h < 0 { h += 1 } else if h >= 1 { h -= 1 }
        return NSColor(hue: h,
                       saturation: x.saturationComponent + (y.saturationComponent - x.saturationComponent) * t,
                       brightness: x.brightnessComponent + (y.brightnessComponent - x.brightnessComponent) * t,
                       alpha: 1)
    }

    /// Perceptual (OKLab) blend: a straight line between two colours without detouring through other hues.
    static func oklabMix(_ a: NSColor, _ b: NSColor, _ t: CGFloat) -> NSColor {
        func lin(_ c: CGFloat) -> CGFloat { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        func gam(_ c: CGFloat) -> CGFloat { c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055 }
        func lab(_ c: NSColor) -> (CGFloat, CGFloat, CGFloat) {
            let s = c.usingColorSpace(.sRGB) ?? c
            let r = lin(s.redComponent), g = lin(s.greenComponent), b = lin(s.blueComponent)
            let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
            let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
            let q = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
            return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * q,
                    1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * q,
                    0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * q)
        }
        let x = lab(a), y = lab(b)
        let L = x.0 + (y.0 - x.0) * t, A = x.1 + (y.1 - x.1) * t, B = x.2 + (y.2 - x.2) * t
        let l = pow(L + 0.3963377774 * A + 0.2158037573 * B, 3)
        let m = pow(L - 0.1055613458 * A - 0.0638541728 * B, 3)
        let q = pow(L - 0.0894841775 * A - 1.2914855480 * B, 3)
        let clamp: (CGFloat) -> CGFloat = { min(1, max(0, $0)) }
        return NSColor(srgbRed: clamp(gam(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * q)),
                       green: clamp(gam(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * q)),
                       blue: clamp(gam(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * q)), alpha: 1)
    }

    /// Compact constructor for the built-ins: colours in order focus, short break, long break, finished, overtime, idle.
    private static func make(_ name: String, _ author: String, _ c: [String], width: Double = 4, glow: Double = 8,
                             track: Double = 0.25, blend: RingBlend = .hue, focus: AlertStyle = .standard, breaks: AlertStyle = .standard,
                             edgeSize: Double = 1, edgeStrength: Double = 0.9, card: String = "clear") -> Theme {
        Theme(name: name, author: author, focus: HexColor(c[0]), shortBreak: HexColor(c[1]), longBreak: HexColor(c[2]),
              done: HexColor(c[3]), overtime: HexColor(c[4]), idle: HexColor(c[5]), ringWidth: width, glow: glow,
              trackOpacity: track, blend: blend, focusAlert: focus.config, breakAlert: breaks.config, edgeSize: edgeSize,
              edgeStrength: edgeStrength, tabBackground: card)
    }

    /// Notchodoro's own themes. Classic (the original look) comes first and is the default.
    static let originals: [Theme] = [
        make("Classic", "", ["#FF5440", "#38C3FF", "#5647FF", "#33FF54", "#DB4DFF", "#9E9E9E"]),
        make("Bold", "", ["#FF4A3D", "#38C3FF", "#5C5CFF", "#2EE66B", "#B65CFF", "#A0A0A0"],
             width: 6, glow: 12, focus: .maximal, breaks: .maximal),
        make("Minimal", "", ["#E6E6E6", "#A8C8E0", "#B0B0D8", "#8FD9A8", "#C9A6FF", "#808080"],
             width: 2, glow: 0, track: 0.18, focus: .minimal, breaks: .minimal, card: "frosted"),
        make("Neon", "", ["#FF2BD6", "#00E5FF", "#7A5CFF", "#39FF14", "#FFE600", "#8A8AA0"],
             width: 5, glow: 16, focus: .maximal, breaks: .flashing, edgeSize: 1.3, edgeStrength: 1),
        make("Ocean", "", ["#2F6BFF", "#7DD3FC", "#818CF8", "#2EE0C0", "#FF7A59", "#8FA3B8"],
             focus: .gentle, breaks: .standard, edgeStrength: 0.7, card: "glass"),
    ]

    /// Long-standing editor/terminal palettes, using each palette's own signature colours
    /// (no forced red → green; colours blend directly so they stay within the palette).
    /// Order: focus, short break, long break, finished, overtime, idle.
    static let classics: [Theme] = [
        make("Catppuccin Mocha", "Palette: Catppuccin",  // mauve → pink; peach overtime
             ["#CBA6F7", "#89DCEB", "#B4BEFE", "#F5C2E7", "#FAB387", "#6C7086"], glow: 10, blend: .direct, card: "glass"),
        make("Catppuccin Latte", "Palette: Catppuccin",  // mauve → pink; peach overtime
             ["#8839EF", "#209FB5", "#7287FD", "#EA76CB", "#FE640B", "#9CA0B0"], glow: 6, blend: .direct, card: "frosted"),
        make("Kanagawa", "Palette: Kanagawa",            // crystal blue → carp yellow; samurai red overtime
             ["#7E9CD8", "#7AA89F", "#957FB8", "#E6C384", "#E82424", "#727169"], width: 5, glow: 6, blend: .direct, card: "glass"),
        make("Tokyo Night", "Palette: Tokyo Night",      // blue → magenta; orange overtime
             ["#7AA2F7", "#7DCFFF", "#73DACA", "#BB9AF7", "#FF9E64", "#565F89"], glow: 12, blend: .direct, focus: .maximal),
        make("Dracula", "Palette: Dracula",              // purple → pink; red overtime
             ["#BD93F9", "#8BE9FD", "#50FA7B", "#FF79C6", "#FF5555", "#6272A4"], width: 5, glow: 12, blend: .direct,
             focus: .maximal, breaks: .maximal),
        make("Nord", "Palette: Nord",                    // frost blues; aurora orange overtime
             ["#5E81AC", "#8FBCBB", "#81A1C1", "#88C0D0", "#D08770", "#616E88"], glow: 4, blend: .direct,
             focus: .gentle, breaks: .gentle, edgeStrength: 0.7, card: "frosted"),
        make("Gruvbox", "Palette: Gruvbox",              // orange → yellow; red overtime
             ["#FE8019", "#8EC07C", "#83A598", "#FABD2F", "#FB4934", "#928374"], width: 5, glow: 6, blend: .direct),
        make("Solarized", "Palette: Solarized",          // blue → cyan; magenta overtime
             ["#268BD2", "#6C71C4", "#859900", "#2AA198", "#D33682", "#657B83"], width: 3, glow: 4, blend: .direct),
        make("Rosé Pine", "Palette: Rosé Pine",          // iris → rose; love overtime (no green in this palette)
             ["#C4A7E7", "#9CCFD8", "#31748F", "#EBBCBA", "#EB6F92", "#6E6A86"], glow: 8, blend: .direct,
             focus: .gentle, breaks: .standard, card: "glass"),
        make("Monokai", "Palette: Monokai",              // yellow → green; pink overtime
             ["#E6DB74", "#66D9EF", "#AE81FF", "#A6E22E", "#F92672", "#75715E"], width: 5, glow: 10, blend: .direct),
        make("One Dark", "Palette: One Dark",            // blue → purple; red overtime
             ["#61AFEF", "#56B6C2", "#98C379", "#C678DD", "#E06C75", "#5C6370"], blend: .direct),
    ]

    static let classic = originals[0]
    static let builtIns = originals + classics
}

// MARK: Theme file format (also used for storage)
//
// {
//   "format": "notchodoro-theme", "version": 1,
//   "name": "Neon", "author": "you",
//   "colors": { "focus": "#FF2BD6", "short_break": "#00E5FF", "long_break": "#7A5CFF",
//               "finished": "#39FF14", "overtime": "#FFE600", "idle": "#8A8AA0" },
//   "ring":   { "thickness": 5, "glow": 16, "track_opacity": 0.55, "blend": "hue" },
//   "alerts": { "focus_end": { "ring_ease": 0, "edges": "steady", "fade_in": 0.8, "brightness": 0.7,
//                              "pulse_every": 1.4, "sound": "default", "sound_name": "Glass", "repeat": "once" },
//               "break_end": "flashing" },          // a preset name works too
//   "edge_glow": { "size": 1.3, "strength": 1.0 },
//   "card":   { "background": "clear" }
// }
// Every field is optional; anything missing or invalid falls back to the Classic theme.

extension CodingUserInfoKey {
    /// Set to true to include the internal `id` (storage); omitted for shared files.
    static let themeIncludesID = CodingUserInfoKey(rawValue: "themeIncludesID")!
}

extension Theme: Codable {
    static let fileFormat = "notchodoro-theme"
    static let fileExtension = "notchodoro-theme"

    private enum K: String, CodingKey {
        case format, version, id, name, author, colors, ring, alerts, card
        case edgeGlow = "edge_glow"
        // Flat keys used by internal storage before the file format existed.
        case focus, shortBreak, longBreak, done, overtime, idle, ringWidth, glow, tabBackground, alert
    }
    private enum C: String, CodingKey { case focus, shortBreak = "short_break", longBreak = "long_break", finished, overtime, idle }
    private enum R: String, CodingKey { case thickness, glow, trackOpacity = "track_opacity", blend }
    private enum A: String, CodingKey { case focusEnd = "focus_end", breakEnd = "break_end" }
    private enum E: String, CodingKey { case size, strength }
    private enum Card: String, CodingKey { case background }

    init(from decoder: Decoder) throws {
        var t = Theme.classic // Classic supplies anything missing
        let k = try decoder.container(keyedBy: K.self)
        func hex<Key: CodingKey>(_ c: KeyedDecodingContainer<Key>, _ key: Key) -> HexColor? {
            (try? c.decodeIfPresent(String.self, forKey: key)).flatMap(HexColor.parse)
        }
        func num<Key: CodingKey>(_ c: KeyedDecodingContainer<Key>, _ key: Key) -> Double? {
            try? c.decodeIfPresent(Double.self, forKey: key)
        }

        t.id = (try? k.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        t.name = (try? k.decodeIfPresent(String.self, forKey: .name)) ?? "Untitled"
        t.author = (try? k.decodeIfPresent(String.self, forKey: .author)) ?? ""

        // Legacy flat storage
        t.focus = hex(k, .focus) ?? t.focus
        t.shortBreak = hex(k, .shortBreak) ?? t.shortBreak
        t.longBreak = hex(k, .longBreak) ?? t.longBreak
        t.done = hex(k, .done) ?? t.done
        t.overtime = hex(k, .overtime) ?? t.overtime
        t.idle = hex(k, .idle) ?? t.idle
        t.ringWidth = num(k, .ringWidth) ?? t.ringWidth
        t.glow = num(k, .glow) ?? t.glow
        t.tabBackground = (try? k.decodeIfPresent(String.self, forKey: .tabBackground)) ?? t.tabBackground
        if let old = try? k.decodeIfPresent(AlertConfig.self, forKey: .alert) {
            t.focusAlert = old
            t.breakAlert = old
        }

        // File format
        if let c = try? k.nestedContainer(keyedBy: C.self, forKey: .colors) {
            t.focus = hex(c, .focus) ?? t.focus
            t.shortBreak = hex(c, .shortBreak) ?? t.shortBreak
            t.longBreak = hex(c, .longBreak) ?? t.longBreak
            t.done = hex(c, .finished) ?? t.done
            t.overtime = hex(c, .overtime) ?? t.overtime
            t.idle = hex(c, .idle) ?? t.idle
        }
        if let r = try? k.nestedContainer(keyedBy: R.self, forKey: .ring) {
            t.ringWidth = num(r, .thickness) ?? t.ringWidth
            t.glow = num(r, .glow) ?? t.glow
            t.trackOpacity = num(r, .trackOpacity) ?? t.trackOpacity
            t.blend = (try? r.decodeIfPresent(String.self, forKey: .blend)).flatMap { RingBlend(rawValue: $0.lowercased()) } ?? t.blend
        }
        if let a = try? k.nestedContainer(keyedBy: A.self, forKey: .alerts) {
            t.focusAlert = (try? a.decodeIfPresent(AlertConfig.self, forKey: .focusEnd)) ?? t.focusAlert
            t.breakAlert = (try? a.decodeIfPresent(AlertConfig.self, forKey: .breakEnd)) ?? t.breakAlert
        }
        if let e = try? k.nestedContainer(keyedBy: E.self, forKey: .edgeGlow) {
            t.edgeSize = num(e, .size) ?? t.edgeSize
            t.edgeStrength = num(e, .strength) ?? t.edgeStrength
        }
        if let c = try? k.nestedContainer(keyedBy: Card.self, forKey: .card) {
            t.tabBackground = (try? c.decodeIfPresent(String.self, forKey: .background)) ?? t.tabBackground
        }
        self = t.clamped()
    }

    func encode(to encoder: Encoder) throws {
        var k = encoder.container(keyedBy: K.self)
        try k.encode(Self.fileFormat, forKey: .format)
        try k.encode(1, forKey: .version)
        if encoder.userInfo[.themeIncludesID] as? Bool == true { try k.encode(id, forKey: .id) }
        try k.encode(name, forKey: .name)
        if !author.isEmpty { try k.encode(author, forKey: .author) }
        var c = k.nestedContainer(keyedBy: C.self, forKey: .colors)
        try c.encode(focus.hex, forKey: .focus)
        try c.encode(shortBreak.hex, forKey: .shortBreak)
        try c.encode(longBreak.hex, forKey: .longBreak)
        try c.encode(done.hex, forKey: .finished)
        try c.encode(overtime.hex, forKey: .overtime)
        try c.encode(idle.hex, forKey: .idle)
        var r = k.nestedContainer(keyedBy: R.self, forKey: .ring)
        try r.encode(ringWidth, forKey: .thickness)
        try r.encode(glow, forKey: .glow)
        try r.encode(trackOpacity, forKey: .trackOpacity)
        try r.encode(blend.rawValue, forKey: .blend)
        var a = k.nestedContainer(keyedBy: A.self, forKey: .alerts)
        try a.encode(focusAlert, forKey: .focusEnd)
        try a.encode(breakAlert, forKey: .breakEnd)
        var e = k.nestedContainer(keyedBy: E.self, forKey: .edgeGlow)
        try e.encode(edgeSize, forKey: .size)
        try e.encode(edgeStrength, forKey: .strength)
        var card = k.nestedContainer(keyedBy: Card.self, forKey: .card)
        try card.encode(tabBackground, forKey: .background)
    }

    /// Pretty JSON for a shareable `.notchodoro-theme` file (no internal id).
    func fileData() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try e.encode(self)
    }
}

// MARK: - Store

/// Holds both profile lists and which one of each is in use. Persists to UserDefaults as JSON.
@MainActor
final class Profiles: ObservableObject {
    static let shared = Profiles()

    @Published private(set) var timers: [TimerPreset]
    @Published private(set) var activeTimerID: UUID
    @Published private(set) var themes: [Theme]
    @Published private(set) var activeThemeID: UUID

    var timer: TimerPreset { timers.first { $0.id == activeTimerID } ?? timers[0] }
    var theme: Theme { themes.first { $0.id == activeThemeID } ?? themes[0] }

    private let d = UserDefaults.standard
    private enum Key {
        static let timers = "timerPresets", activeTimer = "activeTimerPreset"
        static let themes = "themes", activeTheme = "activeTheme"
    }

    private init() {
        let d = UserDefaults.standard
        func load<T: Decodable>(_ key: String) -> T? {
            guard let data = d.data(forKey: key) else { return nil }
            return try? JSONDecoder().decode(T.self, from: data)
        }
        var timers: [TimerPreset] = load(Key.timers) ?? []
        var themes: [Theme] = load(Key.themes) ?? []
        var activeTimer = d.string(forKey: Key.activeTimer).flatMap(UUID.init(uuidString:))
        var activeTheme = d.string(forKey: Key.activeTheme).flatMap(UUID.init(uuidString:))

        if timers.isEmpty {
            timers = TimerPreset.builtIns
            activeTimer = timers[0].id
            // Migrate pre-profile settings: keep custom durations as their own preset.
            let old = (d.object(forKey: "workMinutes") as? Int, d.object(forKey: "shortBreakMinutes") as? Int,
                       d.object(forKey: "longBreakMinutes") as? Int, d.object(forKey: "longBreakEvery") as? Int)
            if old.0 != nil || old.1 != nil || old.2 != nil || old.3 != nil {
                let c = timers[0]
                let mine = TimerPreset(name: "My Timer", focus: old.0 ?? c.focus, shortBreak: old.1 ?? c.shortBreak,
                                       longBreak: old.2 ?? c.longBreak, longBreakEvery: old.3 ?? c.longBreakEvery)
                if (mine.focus, mine.shortBreak, mine.longBreak, mine.longBreakEvery)
                    != (c.focus, c.shortBreak, c.longBreak, c.longBreakEvery) {
                    timers.append(mine)
                    activeTimer = mine.id
                }
            }
        }
        if themes.isEmpty {
            themes = Theme.builtIns
            activeTheme = Theme.classic.id // Classic: the original look
            // Migrate pre-profile look settings into "My Look" (available, not selected).
            if d.object(forKey: "ringWidth") != nil || d.object(forKey: "ringGlow") != nil || d.object(forKey: "tabBackground") != nil {
                var mine = Theme.classic // Classic colours
                mine.id = UUID()
                mine.name = "My Look"
                if let w = d.object(forKey: "ringWidth") as? Double { mine.ringWidth = w }
                if let g = d.object(forKey: "ringGlow") as? Double { mine.glow = g }
                if let b = d.string(forKey: "tabBackground") { mine.tabBackground = b }
                themes.append(mine)
            }
        }
        // Built-ins added in later versions show up once; ones the user deleted don't come back.
        var offered = Set(d.stringArray(forKey: "offeredBuiltIns") ?? [])
        if offered.isEmpty { offered = Set(timers.map { "timer:" + $0.name } + themes.map { "theme:" + $0.name }) }
        for p in TimerPreset.builtIns where !offered.contains("timer:" + p.name) && !timers.contains(where: { $0.name == p.name }) {
            timers.append(p)
        }
        for t in Theme.builtIns where !offered.contains("theme:" + t.name) && !themes.contains(where: { $0.name == t.name }) {
            themes.append(t)
        }
        offered.formUnion(TimerPreset.builtIns.map { "timer:" + $0.name } + Theme.builtIns.map { "theme:" + $0.name })
        d.set(offered.sorted(), forKey: "offeredBuiltIns")

        // 2.3: the unfilled ring was too bright to read progress. Move saved themes still on the old
        // defaults (0.55, or Minimal's 0.35) to the new ones; deliberate values are left alone.
        if !d.bool(forKey: "migrated.trackOpacity") {
            for i in themes.indices {
                let v = themes[i].trackOpacity
                if abs(v - 0.55) < 0.001 { themes[i].trackOpacity = 0.25 }
                else if abs(v - 0.35) < 0.001 && themes[i].name == "Minimal" { themes[i].trackOpacity = 0.18 }
            }
            d.set(true, forKey: "migrated.trackOpacity")
        }

        for k in ["workMinutes", "shortBreakMinutes", "longBreakMinutes", "longBreakEvery", "ringWidth", "ringGlow", "tabBackground"] {
            d.removeObject(forKey: k)
        }

        self.timers = timers
        self.themes = themes
        self.activeTimerID = activeTimer.flatMap { id in timers.contains { $0.id == id } ? id : nil } ?? timers[0].id
        self.activeThemeID = activeTheme.flatMap { id in themes.contains { $0.id == id } ? id : nil } ?? themes[0].id
        save()
    }

    private func save() {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        e.userInfo[.themeIncludesID] = true
        if let data = try? e.encode(timers) { d.set(data, forKey: Key.timers) }
        if let data = try? e.encode(themes) { d.set(data, forKey: Key.themes) }
        d.set(activeTimerID.uuidString, forKey: Key.activeTimer)
        d.set(activeThemeID.uuidString, forKey: Key.activeTheme)
    }

    // MARK: Timer presets

    func selectTimer(_ id: UUID) {
        guard timers.contains(where: { $0.id == id }), id != activeTimerID else { return }
        activeTimerID = id
        save()
    }

    func updateTimer(_ p: TimerPreset) {
        guard let i = timers.firstIndex(where: { $0.id == p.id }) else { return }
        let c = p.clamped()
        guard timers[i] != c else { return }
        timers[i] = c
        save()
    }

    func addTimer() {
        var p = timer
        p.id = UUID()
        p.name = uniqueName("Custom", in: timers.map(\.name))
        timers.append(p)
        activeTimerID = p.id
        save()
    }

    func duplicateTimer() {
        var p = timer
        p.id = UUID()
        p.name = uniqueName(p.name + " copy", in: timers.map(\.name))
        timers.append(p)
        activeTimerID = p.id
        save()
    }

    func deleteTimer() {
        guard timers.count > 1, let i = timers.firstIndex(where: { $0.id == activeTimerID }) else { return }
        timers.remove(at: i)
        activeTimerID = timers[min(i, timers.count - 1)].id
        save()
    }

    // MARK: Themes

    func selectTheme(_ id: UUID) {
        guard themes.contains(where: { $0.id == id }), id != activeThemeID else { return }
        activeThemeID = id
        save()
    }

    func updateTheme(_ t: Theme) {
        guard let i = themes.firstIndex(where: { $0.id == t.id }) else { return }
        var c = t.clamped()
        if t.name.trimmingCharacters(in: .whitespaces).isEmpty { c.name = t.name } // allow clearing while typing
        guard themes[i] != c else { return }
        themes[i] = c
        save()
    }

    enum ImportError: LocalizedError {
        case tooBig, notATheme
        var errorDescription: String? {
            switch self {
            case .tooBig: return "That file is too big to be a theme."
            case .notATheme: return "That file isn't a Notchodoro theme."
            }
        }
    }

    /// Adds a theme from a `.notchodoro-theme` (or .json) file and selects it.
    @discardableResult
    func importTheme(from url: URL) throws -> Theme {
        let data = try Data(contentsOf: url)
        guard data.count < 200_000 else { throw ImportError.tooBig }
        // Must at least look like a theme: our format marker, or a colours block.
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["format"] as? String == Theme.fileFormat || obj["colors"] is [String: Any]
        else { throw ImportError.notATheme }
        var t = try JSONDecoder().decode(Theme.self, from: data)
        t.id = UUID()
        t.name = uniqueName(t.name, in: themes.map(\.name))
        themes.append(t)
        activeThemeID = t.id
        save()
        return t
    }

    func duplicateTheme() {
        var t = theme
        t.id = UUID()
        t.name = uniqueName(t.name + " copy", in: themes.map(\.name))
        themes.append(t)
        activeThemeID = t.id
        save()
    }

    func deleteTheme() {
        guard themes.count > 1, let i = themes.firstIndex(where: { $0.id == activeThemeID }) else { return }
        themes.remove(at: i)
        activeThemeID = themes[min(i, themes.count - 1)].id
        save()
    }

    /// Re-adds any built-in themes and timer presets that were deleted (matched by name).
    func restoreBuiltIns() {
        let tn = Set(timers.map(\.name)), thn = Set(themes.map(\.name))
        timers += TimerPreset.builtIns.filter { !tn.contains($0.name) }.map { var p = $0; p.id = UUID(); return p }
        themes += Theme.builtIns.filter { !thn.contains($0.name) }.map { var t = $0; t.id = UUID(); return t }
        save()
    }

    private func uniqueName(_ base: String, in names: [String]) -> String {
        guard names.contains(base) else { return base }
        var n = 2
        while names.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }
}
