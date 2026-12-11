import AppKit
import SwiftUI

// Settings → Log: big colourful summary squares + a 4-week heatmap on top; the sessions themselves
// are plain rows below (delete on hover / right-click, with undo). Liquid Glass styling on macOS 26+.

/// View state for the Log tab (ObservableObject: the CLT toolchain has no SwiftUI macro plugins, so no @State).
@MainActor
final class LogModel: ObservableObject {
    @Published private(set) var entries: [SessionLog.Entry] = [] // newest first
    @Published var hovered: String?
    @Published private(set) var undoRows: [String]?
    @Published var showColumns = false

    let log: SessionLog
    private var undoExpiry: DispatchWorkItem?

    init(log: SessionLog) {
        self.log = log
        reload()
        NotificationCenter.default.addObserver(forName: SessionLog.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    func reload() { entries = log.entries().reversed() }

    func delete(_ e: SessionLog.Entry) {
        let removed = log.delete(ids: [e.id])
        guard !removed.isEmpty else { return }
        undoRows = (undoRows ?? []) + removed
        undoExpiry?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.undoRows = nil } }
        undoExpiry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }

    func undo() {
        guard let rows = undoRows else { return }
        undoExpiry?.cancel()
        undoRows = nil
        log.restore(rows)
    }

    /// Entries grouped by local day, newest day first.
    var days: [(day: String, items: [SessionLog.Entry])] {
        var out: [(String, [SessionLog.Entry])] = []
        for e in entries {
            if out.last?.0 == e.date { out[out.count - 1].1.append(e) } else { out.append((e.date, [e])) }
        }
        return out.map { (day: $0.0, items: $0.1) }
    }

    func focusSeconds(_ items: [SessionLog.Entry]) -> Int {
        items.filter { $0.type == Phase.work.rawValue }.reduce(0) { $0 + $1.actualSec }
    }

    var todayFocus: Int { focusSeconds(entries.filter { $0.date == Self.dayKey(Date()) }) }
    var weekFocus: Int {
        guard let week = Calendar.current.dateInterval(of: .weekOfYear, for: Date()) else { return 0 }
        return focusSeconds(entries.filter { ($0.start).map(week.contains) ?? false })
    }
    var completedFocus: Int { entries.filter { $0.type == Phase.work.rawValue && $0.outcome == "completed" }.count }

    /// Focus seconds per local day key.
    var focusByDay: [String: Int] {
        var out: [String: Int] = [:]
        for e in entries where e.type == Phase.work.rawValue { out[e.date, default: 0] += e.actualSec }
        return out
    }

    /// Days in a row (ending today, or yesterday if today has none yet) with a completed focus session.
    var streak: Int {
        let done = Set(entries.filter { $0.type == Phase.work.rawValue && $0.outcome == "completed" }.map(\.date))
        let cal = Calendar.current
        var day = Date()
        if !done.contains(Self.dayKey(day)) { day = cal.date(byAdding: .day, value: -1, to: day)! }
        var n = 0
        while done.contains(Self.dayKey(day)) {
            n += 1
            day = cal.date(byAdding: .day, value: -1, to: day)!
        }
        return n
    }

    static func dayKey(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
}

struct LogPane: View {
    @ObservedObject var model: LogModel
    @ObservedObject private var store = Profiles.shared

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    summary
                    heatmap
                    if model.entries.isEmpty {
                        empty
                    } else {
                        ForEach(model.days, id: \.day) { day in
                            daySection(day.day, day.items)
                        }
                    }
                    fileFooter
                }
                .padding(20)
            }
            if model.undoRows != nil { undoBar.padding(.bottom, 16) }
        }
    }

    private var theme: Theme { store.theme }

    // MARK: Summary: big colourful squares

    private var summary: some View {
        HStack(spacing: 12) {
            SummarySquare(title: "Today", value: Fmt.duration(model.todayFocus), symbol: "sun.max.fill",
                          tint: Color(nsColor: theme.focus.nsColor))
            SummarySquare(title: "This week", value: Fmt.duration(model.weekFocus), symbol: "calendar",
                          tint: Color(nsColor: theme.longBreak.nsColor))
            SummarySquare(title: model.streak == 1 ? "Day streak" : "Days streak", value: "\(model.streak)", symbol: "flame.fill",
                          tint: Color(nsColor: theme.overtime.nsColor))
            SummarySquare(title: "Sessions done", value: "\(model.completedFocus)", symbol: "checkmark.seal.fill",
                          tint: doneFill)
        }
    }

    /// Last 4 weeks, one square per day; the more focus, the stronger the colour.
    private var heatmap: some View {
        let cal = Calendar.current
        let thisWeek = cal.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
        let start = cal.date(byAdding: .day, value: -21, to: thisWeek)!
        let byDay = model.focusByDay
        let shown = (0..<28).map { LogModel.dayKey(cal.date(byAdding: .day, value: $0, to: start)!) }
        let top = shown.map { byDay[$0] ?? 0 }.max() ?? 0
        let symbols = cal.veryShortStandaloneWeekdaySymbols
        let firstWeekday = cal.firstWeekday - 1
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Last 4 weeks").font(.headline)
                Spacer()
                HStack(spacing: 3) {
                    Text("Less").font(.caption2).foregroundStyle(.secondary)
                    ForEach(0..<5) { level in
                        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(shade(level)).frame(width: 10, height: 10)
                    }
                    Text("More").font(.caption2).foregroundStyle(.secondary)
                }
            }
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    ForEach(0..<7, id: \.self) { i in
                        Text(symbols[(i + firstWeekday) % 7]).font(.caption2).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    }
                }
                ForEach(0..<4, id: \.self) { week in
                    GridRow {
                        ForEach(0..<7, id: \.self) { dow in
                            let day = cal.date(byAdding: .day, value: week * 7 + dow, to: start)!
                            let key = LogModel.dayKey(day)
                            let secs = byDay[key] ?? 0
                            let future = day > Date()
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(future ? Color.clear : shade(Self.level(secs, max: top)))
                                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(cal.isDateInToday(day) ? Color.primary.opacity(0.65) : Color.primary.opacity(future ? 0.08 : 0),
                                                  lineWidth: cal.isDateInToday(day) ? 2 : 1))
                                .frame(height: 26)
                                .help(future ? "" : "\(Fmt.dayTitle(key)) · \(secs > 0 ? Fmt.duration(secs) : "no focus")")
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    /// 0 = none, then 1–4 relative to the busiest day shown (like a contribution graph), so the
    /// shading stays meaningful whether someone focuses 30 minutes a day or 6 hours.
    private static func level(_ secs: Int, max top: Int) -> Int {
        guard secs > 0, top > 0 else { return 0 }
        return min(4, max(1, Int((Double(secs) / Double(top) * 4).rounded(.up))))
    }

    /// One colour building up: the theme's "finished" colour (calmed down), fainter on quieter days.
    private func shade(_ level: Int) -> Color {
        guard level > 0 else { return Color.primary.opacity(0.07) }
        return doneFill.opacity([0, 0.3, 0.52, 0.76, 1][level])
    }

    /// The "finished" colour tuned for large filled areas: ring colours are made to glow on a thin line,
    /// so neon ones (e.g. Classic's #33FF54) are toned down; soft palettes are left as they are.
    private var doneFill: Color {
        let c = theme.done.nsColor.usingColorSpace(.deviceRGB) ?? theme.done.nsColor
        return Color(nsColor: NSColor(hue: c.hueComponent, saturation: min(c.saturationComponent, 0.62),
                                      brightness: min(c.brightnessComponent, 0.74), alpha: 1))
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "tray").font(.system(size: 30)).foregroundStyle(.tertiary)
            Text("No sessions yet").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    // MARK: Sessions: plain, deletable rows

    private func daySection(_ day: String, _ items: [SessionLog.Entry]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(Fmt.dayTitle(day)).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                let focus = model.focusSeconds(items)
                if focus > 0 {
                    Text("\(Fmt.duration(focus)) focus").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .padding(.horizontal, 6)
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, e in
                    if i > 0 { Divider().padding(.leading, 30) }
                    SessionRow(entry: e, theme: theme, hovered: model.hovered == e.id, onDelete: { model.delete(e) })
                        .onHover { inside in
                            if inside { model.hovered = e.id } else if model.hovered == e.id { model.hovered = nil }
                        }
                        .contextMenu {
                            Button("Delete Session", role: .destructive) { model.delete(e) }
                            Button("Copy Session ID") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(e.id, forType: .string)
                            }
                        }
                }
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
        }
    }

    // MARK: Footer: the raw file

    private var fileFooter: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "doc.text").foregroundStyle(.secondary)
                Text(model.log.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.log.url]) }
                Button("Open CSV") { NSWorkspace.shared.open(model.log.url) }
            }
            .controlSize(.small)
            DisclosureGroup("Columns", isExpanded: $model.showColumns) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                    ForEach(Self.columns, id: \.0) { name, desc in
                        GridRow {
                            Text(name).font(.caption.monospaced())
                            Text(desc).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.top, 6)
            }
            .font(.caption)
        }
        .padding(.top, 8)
    }

    private static let columns: [(String, String)] = [
        ("schema", "format version (2)"),
        ("id", "unique session ID"),
        ("date", "local day it started"),
        ("type", "work · short_break · long_break"),
        ("start / end", "ISO-8601 with UTC offset"),
        ("planned_sec / actual_sec / overtime_sec", "seconds"),
        ("outcome", "completed · stopped_early · app_quit"),
        ("timer_preset", "timer preset used"),
    ]

    // MARK: Undo

    private var undoBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "trash").foregroundStyle(.secondary)
            Text(model.undoRows?.count == 1 ? "Session deleted" : "\(model.undoRows?.count ?? 0) sessions deleted")
            Button("Undo") { model.undo() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassCard(cornerRadius: 22, tint: .gray)
        .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
    }
}

// MARK: - Pieces

/// A big colourful summary square.
private struct SummarySquare: View {
    let title: String
    let value: String
    let symbol: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(Circle().fill(.white.opacity(0.9)))
            Spacer(minLength: 8)
            Text(value).font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(title).font(.callout.weight(.medium)).opacity(0.85)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .aspectRatio(1, contentMode: .fit)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(colors: [tint, tint.opacity(0.72)], startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .glassCard(cornerRadius: 24, tint: tint)
        .shadow(color: tint.opacity(0.35), radius: 10, y: 4)
    }
}

/// One session: deliberately plain. A small colour dot is the only accent.
private struct SessionRow: View {
    let entry: SessionLog.Entry
    let theme: Theme
    let hovered: Bool
    let onDelete: () -> Void

    private var phase: Phase { Phase(rawValue: entry.type) ?? .work }

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(Color(nsColor: theme.color(phase))).frame(width: 8, height: 8)
            Text(phase.title).frame(width: 84, alignment: .leading)
            Text(timeRange).foregroundStyle(.secondary).frame(width: 130, alignment: .leading)
            Text(duration).frame(width: 110, alignment: .leading)
            Text(outcome).foregroundStyle(.secondary)
            Spacer()
            if !entry.timerPreset.isEmpty {
                Text(entry.timerPreset).font(.caption).foregroundStyle(.tertiary)
            }
            Button(action: onDelete) { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .foregroundStyle(hovered ? Color.red : Color.secondary.opacity(0.35))
                .help("Delete session")
        }
        .font(.callout)
        .monospacedDigit()
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .background(hovered ? Color.primary.opacity(0.04) : .clear)
    }

    private var timeRange: String {
        guard let s = entry.start, let e = entry.end else { return "" }
        return "\(Fmt.time.string(from: s)) – \(Fmt.time.string(from: e))"
    }

    private var duration: String {
        let base = Fmt.duration(entry.actualSec, seconds: true)
        return entry.overtimeSec > 0 ? "\(base) (+\(Fmt.duration(entry.overtimeSec)))" : base
    }

    private var outcome: String {
        switch entry.outcome {
        case "completed": return "Completed"
        case "stopped_early": return "Stopped early"
        case "app_quit": return "App quit"
        default: return entry.outcome
        }
    }
}

private extension View {
    /// Liquid Glass card on macOS 26+, tinted rounded card before that.
    @ViewBuilder
    func glassCard(cornerRadius: CGFloat, tint: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            // Glass on a background layer: applied to the content itself it would cover it.
            self.background(
                shape.fill(tint.opacity(0.10))
                    .glassEffect(.regular.tint(tint.opacity(0.12)), in: shape)
            )
        } else {
            self
                .background(shape.fill(LinearGradient(colors: [tint.opacity(0.20), tint.opacity(0.07)],
                                                       startPoint: .topLeading, endPoint: .bottomTrailing)))
                .overlay(shape.strokeBorder(tint.opacity(0.28), lineWidth: 1))
        }
    }
}

private enum Fmt {
    static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = DateFormatter.dateFormat(fromTemplate: "j:mm", options: 0, locale: .current)
        return f
    }()

    static func duration(_ seconds: Int, seconds showSeconds: Bool = false) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        if h > 0 { return "\(h)h \(String(format: "%02d", m))m" }
        if showSeconds && m < 10 { return m > 0 ? "\(m)m \(String(format: "%02d", s))s" : "\(s)s" }
        return "\(m)m"
    }

    static func dayTitle(_ key: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: key) else { return key }
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        let out = DateFormatter()
        out.setLocalizedDateFormatFromTemplate(cal.isDate(d, equalTo: Date(), toGranularity: .year) ? "EEEEdMMMM" : "EEEEdMMMMyyyy")
        return out.string(from: d)
    }
}
