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

    init(from decoder: Decoder) throws { hex = try decoder.singleValueContainer().decode(String.self) }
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

// MARK: - Themes

/// How strongly "time's up" is shown.
enum AlertStyle: String, Codable, CaseIterable, Identifiable {
    case minimal, standard, maximal
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var summary: String {
        switch self {
        case .minimal: return "Only the notch ring changes colour."
        case .standard: return "The screen edges glow for a few seconds, then just the ring stays lit."
        case .maximal: return "The edges of every screen glow and stay softly lit until you start the next step."
        }
    }
}

struct Theme: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var focus: HexColor       // ring colour at the start of focus
    var shortBreak: HexColor  // … of a short break
    var longBreak: HexColor   // … of a long break
    var done: HexColor        // colour the ring shifts to as it fills (and break overtime)
    var overtime: HexColor    // focus overtime
    var idle: HexColor
    var ringWidth: Double     // pt
    var glow: Double          // pt
    var tabBackground: String // clear | glass | frosted
    var alert: AlertStyle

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
        return Self.blend(color(phase), done.nsColor, CGFloat(min(max(progress, 0), 1)))
    }

    /// Colour once the planned time has passed: focus → `overtime`, breaks stay at `done`.
    func overtimeColor(_ phase: Phase) -> NSColor {
        phase == .work ? overtime.nsColor : done.nsColor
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

    static let builtIns: [Theme] = [
        Theme(name: "Bold", focus: HexColor("#FF4A3D"), shortBreak: HexColor("#38C3FF"), longBreak: HexColor("#5C5CFF"),
              done: HexColor("#2EE66B"), overtime: HexColor("#B65CFF"), idle: HexColor("#A0A0A0"),
              ringWidth: 6, glow: 12, tabBackground: "clear", alert: .maximal),
        Theme(name: "Classic", focus: HexColor("#FF5440"), shortBreak: HexColor("#38C3FF"), longBreak: HexColor("#5647FF"),
              done: HexColor("#33FF54"), overtime: HexColor("#DB4DFF"), idle: HexColor("#9E9E9E"),
              ringWidth: 4, glow: 8, tabBackground: "clear", alert: .standard),
        Theme(name: "Minimal", focus: HexColor("#E6E6E6"), shortBreak: HexColor("#A8C8E0"), longBreak: HexColor("#B0B0D8"),
              done: HexColor("#8FD9A8"), overtime: HexColor("#C9A6FF"), idle: HexColor("#808080"),
              ringWidth: 2, glow: 0, tabBackground: "frosted", alert: .minimal),
        Theme(name: "Neon", focus: HexColor("#FF2BD6"), shortBreak: HexColor("#00E5FF"), longBreak: HexColor("#7A5CFF"),
              done: HexColor("#39FF14"), overtime: HexColor("#FFE600"), idle: HexColor("#8A8AA0"),
              ringWidth: 5, glow: 16, tabBackground: "clear", alert: .maximal),
        Theme(name: "Ocean", focus: HexColor("#2F6BFF"), shortBreak: HexColor("#7DD3FC"), longBreak: HexColor("#818CF8"),
              done: HexColor("#2EE0C0"), overtime: HexColor("#FF7A59"), idle: HexColor("#8FA3B8"),
              ringWidth: 4, glow: 8, tabBackground: "glass", alert: .standard),
    ]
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
            activeTheme = themes[0].id // Bold: strongly visible by default
            // Migrate pre-profile look settings into "My Look" (available, not selected).
            if d.object(forKey: "ringWidth") != nil || d.object(forKey: "ringGlow") != nil || d.object(forKey: "tabBackground") != nil {
                var mine = Theme.builtIns[1] // Classic colours
                mine.id = UUID()
                mine.name = "My Look"
                if let w = d.object(forKey: "ringWidth") as? Double { mine.ringWidth = w }
                if let g = d.object(forKey: "ringGlow") as? Double { mine.glow = g }
                if let b = d.string(forKey: "tabBackground") { mine.tabBackground = b }
                themes.append(mine)
            }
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
        guard let i = themes.firstIndex(where: { $0.id == t.id }), themes[i] != t else { return }
        var t = t
        t.ringWidth = min(max(t.ringWidth, 1), 12)
        t.glow = min(max(t.glow, 0), 24)
        themes[i] = t
        save()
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
