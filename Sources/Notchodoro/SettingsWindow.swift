import AppKit
import ServiceManagement
import SwiftUI

/// The Settings window: Timers · Themes · General · Log, as native toolbar tabs.
@MainActor
final class SettingsWindowController {
    enum Pane: Int, CaseIterable { case timers, themes, general, log }

    private var window: NSWindow?
    private let tabs = NSTabViewController()
    private let log: SessionLog
    private let previewAlert: (Theme) -> Void
    private static let size = NSSize(width: 680, height: 500)

    init(log: SessionLog, previewAlert: @escaping (Theme) -> Void) {
        self.log = log
        self.previewAlert = previewAlert
    }

    func show(_ pane: Pane? = nil) {
        if window == nil { build() }
        if let pane { tabs.selectedTabViewItemIndex = pane.rawValue }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func build() {
        installEditMenu()
        tabs.tabStyle = .toolbar
        add(TimersPane(), "Timers", "timer")
        add(ThemesPane(preview: previewAlert), "Themes", "paintpalette")
        add(GeneralPane(model: GeneralModel()), "General", "gearshape")
        add(LogPane(log: log), "Log", "list.bullet.rectangle")

        let w = NSWindow(contentViewController: tabs)
        w.styleMask = [.titled, .closable]
        w.toolbarStyle = .preference
        w.isReleasedWhenClosed = false
        w.setContentSize(Self.size)
        w.center()
        window = w
    }

    private func add<V: View>(_ view: V, _ title: String, _ symbol: String) {
        let host = NSHostingController(rootView: view.frame(width: Self.size.width, height: Self.size.height))
        host.title = title // shown as the window title for the selected tab
        let item = NSTabViewItem(viewController: host)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        tabs.addTabViewItem(item)
    }

    /// Menu-bar-only apps have no main menu, so ⌘C/⌘V/⌘W wouldn't work in the window without this.
    private func installEditMenu() {
        guard NSApp.mainMenu == nil else { return }
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }
}

// MARK: - Shared pieces

/// One-line explanation at the top of each pane.
private struct PaneHeader: View {
    let symbol: String
    let title: String
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.secondary).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
}

/// Sidebar list with + / − below it. Selecting a row makes it the one in use.
private struct ProfileList<Item: Identifiable, Row: View>: View where Item.ID == UUID {
    let items: [Item]
    let selection: UUID
    let select: (UUID) -> Void
    let add: () -> Void
    let addHelp: String
    let delete: () -> Void
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        VStack(spacing: 0) {
            List(selection: Binding<UUID?>(get: { selection }, set: { if let id = $0 { select(id) } })) {
                ForEach(items) { item in row(item).tag(item.id).padding(.vertical, 3) }
            }
            .listStyle(.sidebar)
            Divider()
            HStack(spacing: 2) {
                Button(action: add) { Image(systemName: "plus").frame(width: 22, height: 20) }
                    .help(addHelp)
                Button(action: delete) { Image(systemName: "minus").frame(width: 22, height: 20) }
                    .help("Delete the selected one")
                    .disabled(items.count <= 1)
                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(6)
        }
        .frame(width: 210)
    }
}

private struct NumberRow: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let unit: String

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                TextField(title, value: $value, format: .number)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 52)
                Stepper(title, value: $value, in: range).labelsHidden()
                Text(unit).foregroundStyle(.secondary).frame(minWidth: 40, alignment: .leading)
            }
        }
    }
}

private extension Color {
    init(_ hex: HexColor) { self.init(nsColor: hex.nsColor) }
}

// MARK: - Timers

private struct TimersPane: View {
    @ObservedObject private var store = Profiles.shared

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(symbol: "timer", title: "Timer presets — how long sessions last",
                       text: "The selected preset is the one in use. Presets only change durations; colours and alerts live in Themes.")
            Divider()
            HStack(spacing: 0) {
                ProfileList(items: store.timers, selection: store.activeTimerID, select: store.selectTimer,
                            add: store.duplicateTimer, addHelp: "New preset (copy of the selected one)",
                            delete: store.deleteTimer) { p in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.name)
                        Text(p.summary).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                Divider()
                editor
            }
        }
    }

    private func bind<T>(_ kp: WritableKeyPath<TimerPreset, T>) -> Binding<T> {
        Binding(get: { store.timer[keyPath: kp] },
                set: { var p = store.timer; p[keyPath: kp] = $0; store.updateTimer(p) })
    }

    private var editor: some View {
        let l = TimerPreset.limits
        return Form {
            Section {
                TextField("Name", text: bind(\.name))
            }
            Section {
                NumberRow(title: "Focus", value: bind(\.focus), range: l.focus, unit: "min")
                NumberRow(title: "Short break", value: bind(\.shortBreak), range: l.shortBreak, unit: "min")
                NumberRow(title: "Long break", value: bind(\.longBreak), range: l.longBreak, unit: "min")
                NumberRow(title: "Long break after", value: bind(\.longBreakEvery), range: l.every, unit: "focus sessions")
            } footer: {
                Text("Changes apply from the next session; a running timer keeps its length.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Themes

private struct ThemesPane: View {
    @ObservedObject private var store = Profiles.shared
    let preview: (Theme) -> Void

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(symbol: "paintpalette", title: "Themes — how it looks and how loudly it alerts",
                       text: "The selected theme is the one in use. Themes never change timings; durations live in Timers.")
            Divider()
            HStack(spacing: 0) {
                ProfileList(items: store.themes, selection: store.activeThemeID, select: store.selectTheme,
                            add: store.duplicateTheme, addHelp: "New theme (copy of the selected one)",
                            delete: store.deleteTheme) { t in
                    HStack(spacing: 8) {
                        Swatches(theme: t)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.name)
                            Text("\(t.alert.title) alert").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Divider()
                editor
            }
        }
    }

    private func bind<T>(_ kp: WritableKeyPath<Theme, T>) -> Binding<T> {
        Binding(get: { store.theme[keyPath: kp] },
                set: { var t = store.theme; t[keyPath: kp] = $0; store.updateTheme(t) })
    }

    private func color(_ kp: WritableKeyPath<Theme, HexColor>) -> Binding<Color> {
        Binding(get: { Color(store.theme[keyPath: kp]) },
                set: { var t = store.theme; t[keyPath: kp] = HexColor(NSColor($0)); store.updateTheme(t) })
    }

    private var editor: some View {
        let t = store.theme
        return Form {
            Section {
                TextField("Name", text: bind(\.name))
            }
            Section("When time's up") {
                Picker("Alert", selection: bind(\.alert)) {
                    ForEach(AlertStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent {
                    Button("Preview") { preview(t) }.disabled(t.alert == .minimal)
                } label: {
                    Text(t.alert.summary).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section("Colours") {
                RingPreview(theme: t)
                ColorPicker("Focus", selection: color(\.focus), supportsOpacity: false)
                ColorPicker("Short break", selection: color(\.shortBreak), supportsOpacity: false)
                ColorPicker("Long break", selection: color(\.longBreak), supportsOpacity: false)
                ColorPicker("Finished (ring fills towards this)", selection: color(\.done), supportsOpacity: false)
                ColorPicker("Focus overtime", selection: color(\.overtime), supportsOpacity: false)
                ColorPicker("Idle", selection: color(\.idle), supportsOpacity: false)
            }
            Section("Ring") {
                LabeledContent("Thickness") {
                    HStack {
                        Slider(value: bind(\.ringWidth), in: 1...12, step: 1).frame(width: 180)
                        Text("\(Int(t.ringWidth)) pt").monospacedDigit().foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                    }
                }
                LabeledContent("Glow") {
                    HStack {
                        Slider(value: bind(\.glow), in: 0...24, step: 1).frame(width: 180)
                        Text(t.glow == 0 ? "Off" : "\(Int(t.glow)) pt").monospacedDigit().foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                    }
                }
                Picker("Hover card background", selection: bind(\.tabBackground)) {
                    Text("Clear glass").tag("clear")
                    Text("Glass").tag("glass")
                    Text("Frosted").tag("frosted")
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct Swatches: View {
    let theme: Theme
    var body: some View {
        HStack(spacing: -3) {
            ForEach(Array([theme.focus, theme.done, theme.overtime].enumerated()), id: \.offset) { _, c in
                Circle().fill(Color(c)).frame(width: 12, height: 12)
                    .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
            }
        }
    }
}

/// How the ring's colour moves through each phase, ending in the overtime colour.
private struct RingPreview: View {
    let theme: Theme
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            row("Focus", .work)
            row("Short break", .shortBreak)
            row("Long break", .longBreak)
        }
        .padding(.vertical, 2)
    }

    private func row(_ title: String, _ phase: Phase) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.caption).foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
            Capsule()
                .fill(LinearGradient(colors: (0...10).map { Color(nsColor: theme.progressColor(phase, Double($0) / 10)) },
                                     startPoint: .leading, endPoint: .trailing))
                .frame(height: CGFloat(max(4, min(theme.ringWidth, 10))))
                .shadow(color: Color(nsColor: theme.color(phase)).opacity(theme.glow > 0 ? 0.6 : 0),
                        radius: CGFloat(theme.glow / 3))
            Capsule().fill(Color(nsColor: theme.overtimeColor(phase)))
                .frame(width: 26, height: CGFloat(max(4, min(theme.ringWidth, 10))))
                .help("Overtime")
        }
    }
}

// MARK: - General

/// View state for General (plain ObservableObject: the CLT toolchain has no SwiftUI macro plugins, so no @State).
@MainActor
private final class GeneralModel: ObservableObject {
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var loginError: String?
    @Published var restored = false

    func setLaunchAtLogin(_ on: Bool) {
        let svc = SMAppService.mainApp
        do {
            if on {
                try svc.register()
                if svc.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            } else {
                try svc.unregister()
            }
            loginError = nil
        } catch {
            loginError = "\(error.localizedDescription) Tip: move Notchodoro.app into /Applications first."
        }
        launchAtLogin = svc.status == .enabled
    }
}

private struct GeneralPane: View {
    @ObservedObject var model: GeneralModel
    @AppStorage("sound") private var sound: SoundLevel = .soft
    @AppStorage("notchTabOnHover") private var tabOnHover = true
    @AppStorage("showRingWhenIdle") private var ringWhenIdle = true
    @AppStorage("showMenuBarTimer") private var menuBarTimer = false

    var body: some View {
        Form {
            Section("Sound") {
                Picker("When a timer ends", selection: $sound) {
                    ForEach(SoundLevel.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                LabeledContent("") {
                    Button("Test Sound") { Sound.play(for: .work, level: sound == .off ? .soft : sound) }
                }
            }
            Section("Notch") {
                Toggle("Open the card when hovering the notch", isOn: $tabOnHover)
                Toggle("Show the ring when idle", isOn: $ringWhenIdle)
                Toggle("Show the countdown in the menu bar", isOn: $menuBarTimer)
            }
            Section {
                Toggle("Launch at Login", isOn: Binding(get: { model.launchAtLogin }, set: model.setLaunchAtLogin))
                if let loginError = model.loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
            }
            Section {
                LabeledContent("Built-in timers & themes") {
                    Button(model.restored ? "Restored" : "Restore Missing") {
                        Profiles.shared.restoreBuiltIns()
                        model.restored = true
                    }
                    .disabled(model.restored)
                }
            } footer: {
                Text("Adds back any built-in presets or themes you deleted. Your own are kept.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Log

private struct LogPane: View {
    let log: SessionLog

    private let columns: [(String, String)] = [
        ("schema", "Format version (2)"),
        ("id", "Unique session ID — use it to avoid importing a session twice"),
        ("date", "Local day the session started (YYYY-MM-DD)"),
        ("type", "work · short_break · long_break"),
        ("start / end", "ISO-8601 time with UTC offset"),
        ("planned_sec", "Planned length, seconds"),
        ("actual_sec", "How long it actually ran, seconds"),
        ("overtime_sec", "Time past the planned length, seconds"),
        ("outcome", "completed · stopped_early · app_quit"),
        ("timer_preset", "Name of the timer preset used"),
    ]

    var body: some View {
        Form {
            Section {
                LabeledContent("File") {
                    Text(log.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .textSelection(.enabled).font(.callout.monospaced()).foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([log.url]) }
                    Button("Open Log") { NSWorkspace.shared.open(log.url) }
                }
            } footer: {
                Text("One row per session, saved when it ends. Testing mode isn't logged.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Columns (format v2)") {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    ForEach(columns, id: \.0) { name, desc in
                        GridRow {
                            Text(name).font(.callout.monospaced())
                            Text(desc).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
