import AppKit

/// Checks GitHub for a newer release (on launch, then daily) and offers to update.
/// Sends one anonymous GET to the public GitHub API; nothing about the user.
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    static let repo = "reallyjustalan/notchodoro"
    /// NOTCHODORO_UPDATE_URL: dev/testing override (e.g. a file:// URL to a fake release JSON).
    private static var feedURL: URL {
        ProcessInfo.processInfo.environment["NOTCHODORO_UPDATE_URL"].flatMap(URL.init(string:))
            ?? URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!
    }

    enum Status: Equatable {
        case idle, checking, upToDate, available(String), failed
    }

    @Published private(set) var status = Status.idle
    @Published private(set) var lastChecked: Date?
    private(set) var releaseURL = URL(string: "https://github.com/\(repo)/releases/latest")!
    var onChange: (() -> Void)?

    private let d = UserDefaults.standard
    private var timer: Timer?

    var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    var automatic: Bool {
        get { d.object(forKey: "checkForUpdates") as? Bool ?? true }
        set { d.set(newValue, forKey: "checkForUpdates"); schedule() }
    }

    /// The newer version to tell the user about (nil if none, or they chose to skip it).
    var available: String? {
        guard case .available(let v) = status, v != d.string(forKey: "skippedVersion") else { return nil }
        return v
    }

    /// Installed with Homebrew? Then updating is a brew command; otherwise the release page.
    var installedWithBrew: Bool {
        ["/opt/homebrew/Caskroom/notchodoro", "/usr/local/Caskroom/notchodoro"]
            .contains { FileManager.default.fileExists(atPath: $0) }
    }

    func start() {
        schedule()
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            MainActor.assumeIsolated { if self?.automatic == true { self?.check() } }
        }
    }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard automatic else { return }
        let t = Timer(timeInterval: 24 * 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        t.tolerance = 3600
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func check() {
        guard status != .checking else { return }
        status = .checking
        var req = URLRequest(url: Self.feedURL, timeoutInterval: 15)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Notchodoro/\(current)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, _, error in
            let release = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let tag = release?["tag_name"] as? String
            let page = (release?["html_url"] as? String).flatMap(URL.init(string:))
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.lastChecked = Date()
                    guard error == nil, let tag else { self.status = .failed; self.onChange?(); return }
                    let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
                    if let page { self.releaseURL = page }
                    self.status = Self.isNewer(latest, than: self.current) ? .available(latest) : .upToDate
                    self.onChange?()
                }
            }
        }.resume()
    }

    /// Numeric compare: "2.10" > "2.9", "2.3.1" > "2.3".
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    // MARK: - Updating

    /// Asks what to do about an available update.
    func offerUpdate() {
        guard case .available(let v) = status else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Notchodoro \(v) is available"
        alert.informativeText = installedWithBrew
            ? "You have \(current). Update Now opens Terminal and runs:\n\nbrew update && brew upgrade --cask notchodoro\n\nNotchodoro quits and reopens when it's done; a running session is saved first."
            : "You have \(current). Download the new version from the release page."
        alert.addButton(withTitle: installedWithBrew ? "Update Now" : "Open Release Page")
        alert.addButton(withTitle: "Release Notes")
        alert.addButton(withTitle: "Later")
        alert.addButton(withTitle: "Skip This Version")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if installedWithBrew { runBrewUpgrade() } else { NSWorkspace.shared.open(releaseURL) }
        case .alertSecondButtonReturn:
            NSWorkspace.shared.open(releaseURL)
        case NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 1):
            d.set(v, forKey: "skippedVersion")
            onChange?()
        default:
            break
        }
    }

    /// Opens Terminal with a visible script: brew update + upgrade, then reopen the app.
    /// (A .command file runs in Terminal without needing Automation permission.)
    private func runBrewUpgrade() {
        let brew = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) } ?? "brew"
        let script = """
        #!/bin/bash
        echo "Updating Notchodoro…"
        echo
        set -x
        "\(brew)" update && "\(brew)" upgrade --cask notchodoro
        { set +x; } 2>/dev/null
        echo
        # Not notarized yet: clear the download quarantine so macOS doesn't ask for "Open Anyway" again.
        xattr -dr com.apple.quarantine /Applications/Notchodoro.app 2>/dev/null
        open -a Notchodoro
        echo "Done. You can close this window."
        """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Update Notchodoro.command")
        do {
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            NSWorkspace.shared.open(url)
        } catch {
            NSWorkspace.shared.open(releaseURL)
        }
    }
}
