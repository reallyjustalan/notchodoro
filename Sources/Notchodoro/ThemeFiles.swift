import AppKit
import UniformTypeIdentifiers

/// Importing and exporting `.notchodoro-theme` files (format: see Profiles.swift / themes/README.md).
@MainActor
enum ThemeFiles {
    static let type = UTType(exportedAs: "com.alan.notchodoro.theme", conformingTo: .json)
    static let communityURL = URL(string: "https://github.com/reallyjustalan/notchodoro/tree/main/themes")!

    /// Imports files, selecting the last one. Shows an alert for any that fail. Returns the last imported theme.
    @discardableResult
    static func importThemes(_ urls: [URL]) -> Theme? {
        var last: Theme?
        var failures: [String] = []
        for url in urls {
            do { last = try Profiles.shared.importTheme(from: url) } catch {
                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty {
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert()
            a.messageText = failures.count == 1 ? "Couldn't import theme" : "Couldn't import \(failures.count) themes"
            a.informativeText = failures.joined(separator: "\n")
            a.runModal()
        }
        return last
    }

    static func chooseAndImport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [type, .json]
        panel.allowsMultipleSelection = true
        panel.prompt = "Import"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        importThemes(panel.urls)
    }

    static func export(_ theme: Theme) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = "\(theme.name).\(Theme.fileExtension)"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try theme.fileData().write(to: url)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            let a = NSAlert(error: error)
            a.runModal()
        }
    }
}
