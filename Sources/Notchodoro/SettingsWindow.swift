import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// What a Settings edit should preview live.
enum ThemeChange {
    case none            // e.g. renaming
    case ring            // colours, thickness, glow → sweep the real ring
    case edge            // edge-glow size/brightness → show the edge glow while dragging
    case alert(Phase)    // alert style → play it once
}

/// The Settings window: Timers · Themes · General · Log, as native toolbar tabs.
@MainActor
final class SettingsWindowController {
    enum Pane: Int, CaseIterable { case timers, themes, general, log }

    private var window: NSWindow?
    private let tabs = NSTabViewController()
    private let log: SessionLog
    private let preview: (ThemeChange) -> Void
    private static let size = NSSize(width: 700, height: 540)

    init(log: SessionLog, preview: @escaping (ThemeChange) -> Void) {
        self.log = log
        self.preview = preview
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
        add(ThemesPane(preview: preview), "Themes", "paintpalette")
        add(GeneralPane(model: GeneralModel(), preview: preview), "General", "gearshape")
        add(LogPane(model: LogModel(log: log)), "Log", "list.bullet.rectangle")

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

struct ListSection<Item> {
    var title: String?
    var items: [Item]
}

/// Sidebar list with + / − (and optional extras) below it. Selecting a row makes it the one in use.
private struct ProfileList<Item: Identifiable, Row: View, Extra: View>: View where Item.ID == UUID {
    let sections: [ListSection<Item>]
    let selection: UUID
    let select: (UUID) -> Void
    let add: () -> Void
    let delete: () -> Void
    @ViewBuilder let row: (Item) -> Row
    @ViewBuilder let extra: () -> Extra

    private var count: Int { sections.reduce(0) { $0 + $1.items.count } }

    var body: some View {
        VStack(spacing: 0) {
            List(selection: Binding<UUID?>(get: { selection }, set: { if let id = $0 { select(id) } })) {
                ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                    if let title = section.title {
                        Section(title) { rows(section.items) }
                    } else {
                        rows(section.items)
                    }
                }
            }
            .listStyle(.sidebar)
            Divider()
            HStack(spacing: 2) {
                Button(action: add) { Image(systemName: "plus").frame(width: 22, height: 20) }
                    .help("Duplicate")
                Button(action: delete) { Image(systemName: "minus").frame(width: 22, height: 20) }
                    .help("Delete")
                    .disabled(count <= 1)
                Spacer()
                extra()
            }
            .buttonStyle(.borderless)
            .padding(6)
        }
        .frame(width: 210)
    }

    private func rows(_ items: [Item]) -> some View {
        ForEach(items) { item in row(item).tag(item.id).padding(.vertical, 3) }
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

private struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let label: (Double) -> String

    var body: some View {
        LabeledContent(title) {
            HStack {
                // No `step:` (it draws tick marks); round instead.
                Slider(value: Binding(get: { value }, set: { value = (($0 / step).rounded() * step) }), in: range)
                    .frame(width: 180)
                Text(label(value)).monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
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
        HStack(spacing: 0) {
            ProfileList(sections: [ListSection(items: store.timers)], selection: store.activeTimerID, select: store.selectTimer,
                        add: store.duplicateTimer, delete: store.deleteTimer) { p in
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name)
                    Text(p.summary).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            } extra: { EmptyView() }
            Divider()
            editor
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
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Themes

private struct ThemesPane: View {
    @ObservedObject private var store = Profiles.shared
    let preview: (ThemeChange) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ProfileList(sections: themeSections, selection: store.activeThemeID,
                        select: { store.selectTheme($0); preview(.ring) },
                        add: store.duplicateTheme, delete: store.deleteTheme) { t in
                HStack(spacing: 8) {
                    Swatches(theme: t)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.name)
                        if !t.author.isEmpty && !Theme.builtIns.contains(where: { $0.name == t.name }) {
                            Text(t.author).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } extra: {
                Menu {
                    Button("Import Theme…") { ThemeFiles.chooseAndImport(); preview(.ring) }
                    Button("Export “\(store.theme.name)”…") { ThemeFiles.export(store.theme) }
                    Divider()
                    Button("Browse Community Themes") { NSWorkspace.shared.open(ThemeFiles.communityURL) }
                } label: {
                    Image(systemName: "square.and.arrow.up.on.square")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Import / export themes")
            }
            .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
                for p in providers {
                    _ = p.loadObject(ofClass: URL.self) { url, _ in
                        guard let url else { return }
                        DispatchQueue.main.async {
                            MainActor.assumeIsolated {
                                if ThemeFiles.importThemes([url]) != nil { preview(.ring) }
                            }
                        }
                    }
                }
                return true
            }
            Divider()
            editor
        }
    }

    private func bind<T>(_ kp: WritableKeyPath<Theme, T>, _ change: ThemeChange = .ring) -> Binding<T> {
        Binding(get: { store.theme[keyPath: kp] },
                set: { var t = store.theme; t[keyPath: kp] = $0; store.updateTheme(t); preview(change) })
    }

    private func color(_ kp: WritableKeyPath<Theme, HexColor>) -> Binding<Color> {
        Binding(get: { Color(store.theme[keyPath: kp]) },
                set: { var t = store.theme; t[keyPath: kp] = HexColor(NSColor($0)); store.updateTheme(t); preview(.ring) })
    }

    /// Notchodoro's own themes, then the classic palettes, then everything else (yours / imported).
    private var themeSections: [ListSection<Theme>] {
        let originals = Set(Theme.originals.map(\.name)), classics = Set(Theme.classics.map(\.name))
        let sections = [
            ListSection(title: "Notchodoro", items: store.themes.filter { originals.contains($0.name) }),
            ListSection(title: "Classics", items: store.themes.filter { classics.contains($0.name) }),
            ListSection(title: "Yours", items: store.themes.filter { !originals.contains($0.name) && !classics.contains($0.name) }),
        ]
        return sections.filter { !$0.items.isEmpty }
    }

    private func alertBind<T>(_ akp: WritableKeyPath<Theme, AlertConfig>, _ kp: WritableKeyPath<AlertConfig, T>,
                              _ phase: Phase) -> Binding<T> {
        Binding(get: { store.theme[keyPath: akp][keyPath: kp] },
                set: { var t = store.theme; t[keyPath: akp][keyPath: kp] = $0; store.updateTheme(t); preview(.alert(phase)) })
    }

    /// Every part of an alert, explicitly; the preset picker just fills these in.
    @ViewBuilder
    private func alertSection(_ title: String, _ akp: WritableKeyPath<Theme, AlertConfig>, _ phase: Phase) -> some View {
        let a = store.theme[keyPath: akp]
        let lim = AlertConfig.limits
        Section(title) {
            LabeledContent("Preset") {
                HStack(spacing: 8) {
                    Picker("Preset", selection: Binding<AlertStyle?>(
                        get: { a.preset },
                        set: {
                            guard let style = $0 else { return }
                            var t = store.theme
                            var c = style.config
                            c.soundName = t[keyPath: akp].soundName // presets don't change which sound
                            t[keyPath: akp] = c
                            store.updateTheme(t)
                            preview(.alert(phase))
                        }
                    )) {
                        ForEach(AlertStyle.allCases) { Text($0.title).tag(Optional($0)) }
                        if a.preset == nil { Text("Custom").tag(AlertStyle?.none) }
                    }
                    .labelsHidden()
                    .frame(width: 130)
                    Button { preview(.alert(phase)) } label: { Image(systemName: "play.fill") }
                        .buttonStyle(.borderless)
                        .help("Preview")
                }
            }
            Picker("Ring colour", selection: Binding<Bool>(
                get: { a.ringEase > 0 },
                set: { gradual in alertBind(akp, \.ringEase, phase).wrappedValue = gradual ? (a.ringEase > 0 ? a.ringEase : 30) : 0 }
            )) {
                Text("Switch instantly").tag(false)
                Text("Change gradually").tag(true)
            }
            if a.ringEase > 0 {
                SliderRow(title: "Over", value: alertBind(akp, \.ringEase, phase), range: 5...lim.ringEase.upperBound, step: 5) { seconds($0) }
            }
            Picker("Screen edges", selection: alertBind(akp, \.edges, phase)) {
                ForEach(EdgeMode.allCases) { Text($0.title).tag($0) }
            }
            if a.edges != .off {
                SliderRow(title: "Fade in", value: alertBind(akp, \.fadeIn, phase), range: lim.fadeIn.lowerBound...60, step: 0.1) { seconds($0) }
                SliderRow(title: "Brightness", value: alertBind(akp, \.brightness, phase), range: lim.brightness, step: 0.05) { "\(Int(($0 * 100).rounded()))%" }
            }
            if a.edges == .pulse {
                SliderRow(title: "Pulse every", value: alertBind(akp, \.pulseEvery, phase), range: lim.pulseEvery, step: 0.1) { seconds($0) }
            }
            soundRow(akp, phase, a)
            Picker("Volume", selection: alertBind(akp, \.sound, phase)) {
                ForEach(AlertSound.allCases) { Text($0.title).tag($0) }
            }
            if a.sound != .off {
                Picker("Repeat", selection: alertBind(akp, \.soundRepeat, phase)) {
                    ForEach(SoundRepeat.allCases) { Text($0.title).tag($0) }
                }
            }
        }
    }

    /// Which sound: default, yours (added + ~/Library/Sounds), or the Mac's built-in ones.
    private func soundRow(_ akp: WritableKeyPath<Theme, AlertConfig>, _ phase: Phase, _ a: AlertConfig) -> some View {
        let library = Sound.library()
        let yours = library.filter { $0.source != .system }, mac = library.filter { $0.source == .system }
        let fallback = Sound.defaultName(for: phase)
        let missing = a.soundName.map { name in !library.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame } } ?? false
        let set: (String?) -> Void = { alertBind(akp, \.soundName, phase).wrappedValue = $0 }
        return LabeledContent("Sound") {
            Menu {
                Button("Default (\(fallback))") { set(nil) }
                if !yours.isEmpty {
                    Section("Your sounds") { ForEach(yours) { item in Button(item.name) { set(item.name) } } }
                }
                Section("Mac sounds") { ForEach(mac) { item in Button(item.name) { set(item.name) } } }
                Divider()
                Button("Add Sound…") { if let name = Sound.chooseAndImport() { set(name) } }
                Button("Show Sounds Folder") {
                    try? FileManager.default.createDirectory(at: Sound.addedFolder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(Sound.addedFolder)
                }
            } label: {
                Text(a.soundName.map { missing ? "\($0) (missing → \(fallback))" : $0 } ?? "Default (\(fallback))")
            }
            .fixedSize()
        }
    }

    private func seconds(_ v: Double) -> String {
        v < 10 ? String(format: "%.1f s", v) : v < 120 ? "\(Int(v.rounded())) s" : String(format: "%d:%02d", Int(v) / 60, Int(v) % 60)
    }

    private var editor: some View {
        let t = store.theme
        return Form {
            Section {
                TextField("Name", text: bind(\.name, .none))
            }
            alertSection("When focus ends", \.focusAlert, .work)
            alertSection("When a break ends", \.breakAlert, .shortBreak)
            Section("Colours") {
                RingPreview(theme: t)
                ColorPicker("Focus", selection: color(\.focus), supportsOpacity: false)
                ColorPicker("Break", selection: color(\.shortBreak), supportsOpacity: false)
                ColorPicker("Finished", selection: color(\.done), supportsOpacity: false)
                ColorPicker("Overtime", selection: color(\.overtime), supportsOpacity: false)
            }
            Section("Ring") {
                SliderRow(title: "Thickness", value: bind(\.ringWidth), range: 1...12, step: 1) { "\(Int($0)) pt" }
                SliderRow(title: "Glow", value: bind(\.glow), range: 0...24, step: 1) { $0 == 0 ? "Off" : "\(Int($0)) pt" }
                SliderRow(title: "Unfilled ring", value: bind(\.trackOpacity), range: 0...1, step: 0.05) { "\(Int(($0 * 100).rounded()))%" }
            }
            Section {
                DisclosureGroup("More options") {
                    ColorPicker("Long break", selection: color(\.longBreak), supportsOpacity: false)
                    ColorPicker("Idle", selection: color(\.idle), supportsOpacity: false)
                    Picker("Colour blend", selection: bind(\.blend)) {
                        ForEach(RingBlend.allCases) { Text($0.title).tag($0) }
                    }
                    SliderRow(title: "Edge glow size", value: bind(\.edgeSize, .edge), range: 0.5...2, step: 0.1) { String(format: "%.1f×", $0) }
                    SliderRow(title: "Edge glow brightness", value: bind(\.edgeStrength, .edge), range: 0.2...1, step: 0.05) { "\(Int(($0 * 100).rounded()))%" }
                    Picker("Card background", selection: bind(\.tabBackground, .none)) {
                        Text("Clear glass").tag("clear")
                        Text("Glass").tag("glass")
                        Text("Frosted").tag("frosted")
                    }
                    TextField("Author", text: bind(\.author, .none))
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
            row("Break", .shortBreak)
            row("Long break", .longBreak)
        }
        .padding(.vertical, 2)
    }

    private func row(_ title: String, _ phase: Phase) -> some View {
        let h = CGFloat(max(3, min(theme.ringWidth, 10)))
        return HStack(spacing: 8) {
            Text(title).font(.caption).foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
            ZStack {
                Capsule().fill(Color(nsColor: theme.color(phase)).opacity(theme.trackOpacity * 0.6))
                Capsule()
                    .fill(LinearGradient(colors: (0...10).map { Color(nsColor: theme.progressColor(phase, Double($0) / 10)) },
                                         startPoint: .leading, endPoint: .trailing))
                    .shadow(color: Color(nsColor: theme.color(phase)).opacity(theme.glow > 0 ? 0.6 : 0),
                            radius: CGFloat(theme.glow / 3))
            }
            .frame(height: h)
            Capsule().fill(Color(nsColor: theme.overtimeColor(phase)))
                .frame(width: 26, height: h)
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
            loginError = "\(error.localizedDescription) Move Notchodoro.app into /Applications first."
        }
        launchAtLogin = svc.status == .enabled
    }
}

private struct GeneralPane: View {
    @ObservedObject var model: GeneralModel
    @ObservedObject private var updates = UpdateChecker.shared
    let preview: (ThemeChange) -> Void
    @AppStorage("sound") private var sound: SoundLevel = .soft
    @AppStorage("ringShape") private var shape: RingShape = .notch
    @AppStorage("notchTabOnHover") private var tabOnHover = true
    @AppStorage("showRingWhenIdle") private var ringWhenIdle = true
    @AppStorage("showMenuBarTimer") private var menuBarTimer = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Sound") {
                    HStack {
                        Picker("Sound", selection: $sound) {
                            ForEach(SoundLevel.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        Button { Sound.play(for: .work, level: sound == .off ? .soft : sound) } label: { Image(systemName: "play.fill") }
                            .buttonStyle(.borderless)
                            .help("Test")
                    }
                }
            }
            Section {
                Picker("Ring", selection: Binding(get: { shape }, set: { shape = $0; preview(.ring) })) {
                    ForEach(RingShape.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if shape == .notch && !NotchGeometry.anyRealNotch {
                    Text("No notch on this display, so one is drawn.").font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Show ring when idle", isOn: $ringWhenIdle)
                Toggle("Open card on hover", isOn: $tabOnHover)
                Toggle("Countdown in menu bar", isOn: $menuBarTimer)
            }
            Section {
                LabeledContent("Version \(updates.current)") {
                    HStack(spacing: 10) {
                        switch updates.status {
                        case .checking: ProgressView().controlSize(.small)
                        case .upToDate: Text("Up to date").foregroundStyle(.secondary)
                        case .failed: Text("Couldn't check").foregroundStyle(.secondary)
                        case .available(let v):
                            Button("Update to \(v)…") { updates.offerUpdate() }.buttonStyle(.borderedProminent)
                        case .idle: EmptyView()
                        }
                        Button("Check Now") { updates.check() }.disabled(updates.status == .checking)
                    }
                }
                Toggle("Check for updates automatically", isOn: Binding(get: { updates.automatic }, set: { updates.automatic = $0 }))
            }
            Section {
                Toggle("Launch at login", isOn: Binding(get: { model.launchAtLogin }, set: model.setLaunchAtLogin))
                if let loginError = model.loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
                LabeledContent("Built-in timers & themes") {
                    Button(model.restored ? "Restored" : "Restore") {
                        Profiles.shared.restoreBuiltIns()
                        model.restored = true
                    }
                    .disabled(model.restored)
                }
            }
        }
        .formStyle(.grouped)
    }
}
