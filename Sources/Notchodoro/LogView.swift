import AppKit
import SwiftUI

// Settings → Log: every logged session as a card, grouped by day, with delete + undo.
// Styled after the Liquid Glass look (rounded glass cards, tinted surfaces, capsule chips);
// real glass on macOS 26+, tinted cards before that.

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

    // MARK: Summary tiles

    private var summary: some View {
        HStack(spacing: 10) {
            StatTile(title: "Today", value: Fmt.duration(model.todayFocus), symbol: "sun.max.fill", tint: Color(nsColor: theme.focus.nsColor))
            StatTile(title: "This week", value: Fmt.duration(model.weekFocus), symbol: "calendar", tint: Color(nsColor: theme.longBreak.nsColor))
            StatTile(title: "Sessions done", value: "\(model.completedFocus)", symbol: "checkmark.seal.fill", tint: Color(nsColor: theme.done.nsColor))
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "tray").font(.system(size: 30)).foregroundStyle(.tertiary)
            Text("No sessions yet").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    // MARK: Days

    private func daySection(_ day: String, _ items: [SessionLog.Entry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(Fmt.dayTitle(day)).font(.title3.weight(.semibold))
                Spacer()
                let focus = model.focusSeconds(items)
                if focus > 0 {
                    Text("\(Fmt.duration(focus)) focus").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .padding(.horizontal, 4)
            ForEach(items) { e in
                SessionCard(entry: e, theme: theme, hovered: model.hovered == e.id,
                            onDelete: { model.delete(e) })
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

private struct StatTile: View {
    let title: String
    let value: String
    let symbol: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Circle().fill(tint.gradient))
            Text(value).font(.title2.weight(.semibold)).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassCard(cornerRadius: 20, tint: tint)
    }
}

private struct SessionCard: View {
    let entry: SessionLog.Entry
    let theme: Theme
    let hovered: Bool
    let onDelete: () -> Void

    private var phase: Phase { Phase(rawValue: entry.type) ?? .work }
    private var tint: Color { Color(nsColor: theme.color(phase)) }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.gradient))

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(phase.title).font(.headline)
                    Chip(text: outcomeTitle, symbol: outcomeSymbol, tint: outcomeTint)
                    if !entry.timerPreset.isEmpty {
                        Chip(text: entry.timerPreset, symbol: "timer", tint: .secondary)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                    Text(timeRange).foregroundStyle(.secondary)
                    Text(Fmt.duration(entry.actualSec, seconds: true)).fontWeight(.medium)
                    if entry.overtimeSec > 0 {
                        Text("+\(Fmt.duration(entry.overtimeSec, seconds: true))")
                            .foregroundStyle(Color(nsColor: theme.overtimeColor(phase)))
                    }
                    Text("of \(Fmt.duration(entry.plannedSec))").foregroundStyle(.tertiary)
                }
                .font(.callout)
                .monospacedDigit()
                ProgressStrip(entry: entry, theme: theme, phase: phase)
            }

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.red.opacity(hovered ? 0.15 : 0)))
                    .foregroundStyle(hovered ? Color.red : Color.clear)
            }
            .buttonStyle(.plain)
            .help("Delete session")
            .disabled(!hovered)
        }
        .padding(12)
        .glassCard(cornerRadius: 18, tint: tint)
    }

    private var symbol: String {
        switch phase {
        case .work: return "brain.head.profile"
        case .shortBreak: return "cup.and.saucer.fill"
        case .longBreak: return "sun.max.fill"
        case .idle: return "circle"
        }
    }

    private var outcomeTitle: String {
        switch entry.outcome {
        case "completed": return "Completed"
        case "stopped_early": return "Stopped early"
        case "app_quit": return "App quit"
        default: return entry.outcome
        }
    }

    private var outcomeSymbol: String {
        switch entry.outcome {
        case "completed": return "checkmark"
        case "stopped_early": return "stop.fill"
        default: return "power"
        }
    }

    private var outcomeTint: Color {
        switch entry.outcome {
        case "completed": return Color(nsColor: theme.done.nsColor)
        case "stopped_early": return .orange
        default: return .secondary
        }
    }

    private var timeRange: String {
        guard let s = entry.start, let e = entry.end else { return "" }
        return "\(Fmt.time.string(from: s)) – \(Fmt.time.string(from: e))"
    }
}

/// Planned length as the track; actual time filled in the phase colours, overtime past the end in the overtime colour.
private struct ProgressStrip: View {
    let entry: SessionLog.Entry
    let theme: Theme
    let phase: Phase

    var body: some View {
        GeometryReader { geo in
            let planned = max(1, Double(entry.plannedSec))
            let total = max(planned, Double(entry.actualSec))
            let w = geo.size.width
            let inTime = min(Double(entry.actualSec), planned) / total * w
            let over = max(0, Double(entry.actualSec) - planned) / total * w
            ZStack(alignment: .leading) {
                Capsule().fill(Color(nsColor: theme.color(phase)).opacity(0.18))
                    .frame(width: planned / total * w)
                HStack(spacing: 0) {
                    Rectangle().fill(LinearGradient(
                        colors: [Color(nsColor: theme.color(phase)),
                                 Color(nsColor: theme.progressColor(phase, min(1, Double(entry.actualSec) / planned)))],
                        startPoint: .leading, endPoint: .trailing))
                        .frame(width: inTime)
                    Rectangle().fill(Color(nsColor: theme.overtimeColor(phase))).frame(width: over)
                }
                .clipShape(Capsule())
            }
        }
        .frame(height: 6)
    }
}

private struct Chip: View {
    let text: String
    let symbol: String
    let tint: Color

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 8, weight: .bold))
            Text(text).font(.caption2.weight(.semibold))
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .foregroundStyle(tint)
        .background(Capsule().fill(tint.opacity(0.15)))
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
