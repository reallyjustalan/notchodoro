import Foundation

/// One CSV row per session in ~/Library/Application Support/Notchodoro/log.csv
///
/// Format v2 (documented in README → "Log format"):
///   schema,id,date,type,start,end,planned_sec,actual_sec,overtime_sec,outcome,timer_preset
///   2,6F1C…,2026-12-10,work,2026-12-10T17:37:08+11:00,2026-12-10T18:03:57+11:00,1500,1609,109,completed,Classic
///
/// - `schema` is on every row so each row is self-describing for importers.
/// - `id` is a UUID: use it to de-duplicate when ingesting repeatedly.
/// - `date` is the local calendar day the session started (for per-day totals).
/// - `start`/`end` are ISO-8601 with the UTC offset, so they're unambiguous across time zones.
/// - Durations are whole seconds.
/// v1 logs (local times, decimal minutes) are migrated automatically on launch.
@MainActor
final class SessionLog {
    static let schema = 2
    static let header = "schema,id,date,type,start,end,planned_sec,actual_sec,overtime_sec,outcome,timer_preset"
    static let v1Header = "date,type,start,end,planned_min,actual_min,overtime_min,outcome"

    /// Posted whenever the log file changes (session saved, deleted, restored).
    static let changed = Notification.Name("NotchodoroSessionLogChanged")

    struct Entry: Identifiable {
        var id: String
        var date: String
        var type: String
        var start: Date?
        var end: Date?
        var plannedSec: Int
        var actualSec: Int
        var overtimeSec: Int
        var outcome: String
        var timerPreset: String
    }

    struct TodayStats {
        var focusSessions = 0
        var focusSeconds: Double = 0
        var breaks = 0
    }

    let url: URL
    /// When true, nothing is written (used by the dev snapshot mode). Testing mode also skips writes.
    var muted = false

    private let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private let isoFormat: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = .current // "2026-12-10T17:37:08+11:00"
        return f
    }()

    init() {
        // NOTCHODORO_LOG_DIR: dev/testing override so tests never touch the real log.
        let dir = ProcessInfo.processInfo.environment["NOTCHODORO_LOG_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Notchodoro", isDirectory: true)
        url = dir.appendingPathComponent("log.csv")
        prepareFile()
    }

    // MARK: - File setup + migration

    private func prepareFile() {
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty else {
            try? (Self.header + "\n").write(to: url, atomically: true, encoding: .utf8)
            return
        }
        if text.hasPrefix(Self.header) { return }
        if text.hasPrefix(Self.v1Header), migrateFromV1(text) { return }
        // Unrecognised (or a failed migration): keep it untouched beside the new log, start fresh.
        let aside = url.deletingLastPathComponent()
            .appendingPathComponent("log-unmigrated-\(Int(Date().timeIntervalSince1970)).csv")
        try? fm.moveItem(at: url, to: aside)
        try? (Self.header + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    /// Converts a v1 log in place. Verifies the result before replacing; returns false (and changes nothing) on any problem.
    private func migrateFromV1(_ text: String) -> Bool {
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.dateFormat = "yyyy-MM-dd HH:mm:ss"
        local.timeZone = .current // v1 stored local wall-clock time; assume it was this time zone

        // Older builds could glue the first row onto the header (missing newline); split it back off.
        var body = String(text.dropFirst(Self.v1Header.count))
        if body.hasPrefix("\n") { body.removeFirst() }
        let rows = body.split(separator: "\n", omittingEmptySubsequences: true)

        var out = [Self.header]
        for line in rows {
            let c = Self.parseCSVLine(String(line))
            guard c.count >= 8,
                  let start = local.date(from: c[2]), let end = local.date(from: c[3]),
                  let plannedMin = Double(c[4]) else { return false }
            let planned = Int((plannedMin * 60).rounded())
            let actual = max(0, Int(end.timeIntervalSince(start).rounded())) // exact, unlike v1's rounded minutes
            out.append(row(Entry(id: UUID().uuidString, date: c[0], type: c[1], start: start, end: end,
                                 plannedSec: planned, actualSec: actual, overtimeSec: max(0, actual - planned),
                                 outcome: c[7], timerPreset: "")))
        }
        let migrated = out.joined(separator: "\n") + "\n"
        // Verify: same number of sessions, all parse back as v2.
        let check = entries(in: migrated)
        guard check.count == rows.count, check.allSatisfy({ $0.start != nil && $0.end != nil }) else { return false }
        do {
            try migrated.write(to: url, atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }

    // MARK: - Writing

    func append(phase: Phase, start: Date, end: Date, planned: TimeInterval, actual: TimeInterval,
                outcome: String, timerPreset: String) {
        guard !muted, !Settings.shared.isTestingMode else { return }
        if !FileManager.default.fileExists(atPath: url.path) { prepareFile() }
        let p = Int(planned.rounded()), a = Int(actual.rounded())
        let line = row(Entry(id: UUID().uuidString, date: dayFormat.string(from: start), type: phase.rawValue,
                             start: start, end: end, plannedSec: p, actualSec: a, overtimeSec: max(0, a - p),
                             outcome: outcome, timerPreset: timerPreset)) + "\n"

        guard let h = try? FileHandle(forUpdating: url) else { return }
        defer { try? h.close() }
        let endOffset = (try? h.seekToEnd()) ?? 0
        var data = Data(line.utf8)
        // If the file was hand-edited and lost its trailing newline, don't glue rows together.
        if endOffset > 0, (try? h.seek(toOffset: endOffset - 1)) != nil,
           let last = try? h.read(upToCount: 1), last != Data("\n".utf8) {
            data.insert(UInt8(ascii: "\n"), at: 0)
        }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: data)
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    // MARK: - Editing

    /// Removes sessions by id. Returns the removed raw rows (for undo). Unparseable lines are kept untouched.
    @discardableResult
    func delete(ids: Set<String>) -> [String] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        guard let header = lines.first else { return [] }
        var kept = [header], removed: [String] = []
        for line in lines.dropFirst() {
            let c = Self.parseCSVLine(line)
            if c.count > 1, ids.contains(c[1]) { removed.append(line) } else { kept.append(line) }
        }
        guard !removed.isEmpty, write(kept) else { return [] }
        return removed
    }

    /// Puts previously deleted rows back, in chronological order.
    func restore(_ rows: [String]) {
        guard !rows.isEmpty, let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        guard let header = lines.first else { return }
        let start: (String) -> Date = { [isoFormat] line in
            let c = Self.parseCSVLine(line)
            return c.count > 4 ? isoFormat.date(from: c[4]) ?? .distantPast : .distantPast
        }
        let body = (Array(lines.dropFirst()) + rows).sorted { start($0) < start($1) }
        write([header] + body)
    }

    @discardableResult
    private func write(_ lines: [String]) -> Bool {
        do {
            try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
            NotificationCenter.default.post(name: Self.changed, object: self)
            return true
        } catch {
            return false
        }
    }

    private func row(_ e: Entry) -> String {
        [String(Self.schema), e.id, e.date, e.type,
         e.start.map(isoFormat.string(from:)) ?? "", e.end.map(isoFormat.string(from:)) ?? "",
         String(e.plannedSec), String(e.actualSec), String(e.overtimeSec), e.outcome, e.timerPreset]
            .map(Self.csvField).joined(separator: ",")
    }

    // MARK: - Reading

    /// All logged sessions, oldest first.
    func entries() -> [Entry] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return entries(in: text)
    }

    private func entries(in text: String) -> [Entry] {
        text.split(separator: "\n").dropFirst().compactMap { line in
            let c = Self.parseCSVLine(String(line))
            guard c.count >= 11, c[0] == String(Self.schema) else { return nil }
            return Entry(id: c[1], date: c[2], type: c[3], start: isoFormat.date(from: c[4]), end: isoFormat.date(from: c[5]),
                         plannedSec: Int(c[6]) ?? 0, actualSec: Int(c[7]) ?? 0, overtimeSec: Int(c[8]) ?? 0,
                         outcome: c[9], timerPreset: c[10])
        }
    }

    func todayStats() -> TodayStats {
        var s = TodayStats()
        let today = dayFormat.string(from: Date())
        for e in entries() where e.date == today {
            if e.type == Phase.work.rawValue {
                s.focusSeconds += Double(e.actualSec)
                if e.outcome == "completed" { s.focusSessions += 1 }
            } else {
                s.breaks += 1
            }
        }
        return s
    }

    // MARK: - CSV helpers

    static func csvField(_ s: String) -> String {
        let clean = s.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        guard clean.contains(where: { $0 == "," || $0 == "\"" }) else { return clean }
        return "\"" + clean.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func parseCSVLine(_ line: String) -> [String] {
        var fields: [String] = [], cur = "", quoted = false
        var it = line.makeIterator()
        while let ch = it.next() {
            if quoted {
                if ch == "\"" {
                    if let next = it.next() {
                        if next == "\"" { cur.append("\"") } else {
                            quoted = false
                            if next == "," { fields.append(cur); cur = "" } else { cur.append(next) }
                        }
                    } else { quoted = false }
                } else { cur.append(ch) }
            } else if ch == "\"" && cur.isEmpty {
                quoted = true
            } else if ch == "," {
                fields.append(cur); cur = ""
            } else if ch != "\r" {
                cur.append(ch)
            }
        }
        fields.append(cur)
        return fields
    }
}
