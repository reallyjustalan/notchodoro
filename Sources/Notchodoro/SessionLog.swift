import Foundation

/// Appends one CSV row per session to ~/Library/Application Support/Notchodoro/log.csv
@MainActor
final class SessionLog {
    static let header = "date,type,start,end,planned_min,actual_min,overtime_min,outcome\n"

    let url: URL
    /// When true, nothing is written (used by the dev snapshot mode). Testing mode also skips writes.
    var muted = false
    private let dayFormat: DateFormatter
    private let timeFormat: DateFormatter

    struct TodayStats {
        var focusSessions = 0
        var focusSeconds: Double = 0
        var breaks = 0
    }

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Notchodoro", isDirectory: true)
        url = dir.appendingPathComponent("log.csv")

        dayFormat = DateFormatter()
        dayFormat.locale = Locale(identifier: "en_US_POSIX")
        dayFormat.dateFormat = "yyyy-MM-dd"
        timeFormat = DateFormatter()
        timeFormat.locale = Locale(identifier: "en_US_POSIX")
        timeFormat.dateFormat = "yyyy-MM-dd HH:mm:ss"

        ensureFile()
    }

    private func ensureFile() {
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: url.path) {
            try? Self.header.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    func append(phase: Phase, start: Date, end: Date, planned: TimeInterval, actual: TimeInterval, outcome: String) {
        guard !muted, !Settings.shared.isTestingMode else { return }
        ensureFile()
        let row = [
            dayFormat.string(from: start),
            phase.rawValue,
            timeFormat.string(from: start),
            timeFormat.string(from: end),
            String(format: "%.1f", planned / 60),
            String(format: "%.1f", actual / 60),
            String(format: "%.1f", max(0, actual - planned) / 60),
            outcome,
        ].joined(separator: ",") + "\n"

        guard let h = try? FileHandle(forUpdating: url) else { return }
        defer { try? h.close() }
        let end = (try? h.seekToEnd()) ?? 0
        var data = Data(row.utf8)
        // If the file was hand-edited and lost its trailing newline, don't glue rows together.
        if end > 0, (try? h.seek(toOffset: end - 1)) != nil,
           let last = try? h.read(upToCount: 1), last != Data("\n".utf8) {
            data.insert(UInt8(ascii: "\n"), at: 0)
        }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: data)
    }

    func todayStats() -> TodayStats {
        var s = TodayStats()
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return s }
        let today = dayFormat.string(from: Date())
        for line in text.split(separator: "\n").dropFirst() {
            let c = line.split(separator: ",", omittingEmptySubsequences: false)
            guard c.count >= 8, c[0] == today else { continue }
            if c[1] == Phase.work.rawValue {
                s.focusSeconds += (Double(c[5]) ?? 0) * 60
                if c[7] == "completed" { s.focusSessions += 1 }
            } else {
                s.breaks += 1
            }
        }
        return s
    }
}
