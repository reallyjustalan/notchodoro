import AppKit
import UniformTypeIdentifiers

/// How many times an alert's sound plays.
enum SoundRepeat: String, Codable, CaseIterable, Identifiable {
    case once, three, untilAct = "until_act"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .once: return "Once"
        case .three: return "3 times"
        case .untilAct: return "Until you act"
        }
    }
}

/// Alert sounds: the Mac's built-in sounds, ~/Library/Sounds, and files the user added (copied into
/// ~/Library/Application Support/Notchodoro/Sounds). Sounds are referred to by name (file name without
/// extension), so a theme naming a built-in sound works on any Mac; unknown names fall back to the default.
@MainActor
enum Sound {
    struct Item: Hashable, Identifiable {
        let name: String
        let url: URL
        let source: Source
        var id: String { name }
        enum Source { case added, user, system }
    }

    /// Defaults when an alert doesn't name a sound.
    static func defaultName(for ended: Phase) -> String { ended == .work ? "Glass" : "Hero" }

    /// Each play is capped at this many seconds (with a fade) unless it repeats until you act.
    static let maxPlaySeconds: TimeInterval = 30
    static let maxImportBytes = 30_000_000

    /// NOTCHODORO_SOUNDS_DIR: dev/testing override so tests never touch the real folder.
    static var addedFolder: URL {
        ProcessInfo.processInfo.environment["NOTCHODORO_SOUNDS_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Notchodoro/Sounds", isDirectory: true)
    }

    private static let audioExtensions: Set<String> = ["aiff", "aif", "aifc", "wav", "mp3", "m4a", "caf", "aac"]

    /// All available sounds. Earlier sources win on a name clash (yours, then ~/Library/Sounds, then built-in).
    static func library() -> [Item] {
        let sources: [(URL, Item.Source)] = [
            (addedFolder, .added),
            (FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Sounds"), .user),
            (URL(fileURLWithPath: "/System/Library/Sounds"), .system),
        ]
        var seen = Set<String>(), out: [Item] = []
        for (dir, source) in sources {
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            for url in files.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending })
            where audioExtensions.contains(url.pathExtension.lowercased()) {
                let name = url.deletingPathExtension().lastPathComponent
                if seen.insert(name.lowercased()).inserted { out.append(Item(name: name, url: url, source: source)) }
            }
        }
        return out
    }

    static func url(named name: String) -> URL? {
        library().first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.url
    }

    /// Copies an audio file into the app's Sounds folder; returns its name.
    static func importFile(_ src: URL) throws -> String {
        let size = (try? src.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= maxImportBytes else {
            throw NSError(domain: "Notchodoro", code: 1, userInfo: [NSLocalizedDescriptionKey: "That file is over 30 MB."])
        }
        guard NSSound(contentsOf: src, byReference: true) != nil else {
            throw NSError(domain: "Notchodoro", code: 2, userInfo: [NSLocalizedDescriptionKey: "That file can't be played."])
        }
        try FileManager.default.createDirectory(at: addedFolder, withIntermediateDirectories: true)
        let base = src.deletingPathExtension().lastPathComponent, ext = src.pathExtension
        let taken = Set(library().map { $0.name.lowercased() })
        var name = base, n = 2
        while taken.contains(name.lowercased()) { name = "\(base) \(n)"; n += 1 }
        try FileManager.default.copyItem(at: src, to: addedFolder.appendingPathComponent(name).appendingPathExtension(ext))
        return name
    }

    /// Open panel → import. Returns the new sound's name, or nil if cancelled / failed (failure shows an alert).
    static func chooseAndImport() -> String? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.prompt = "Add Sound"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do { return try importFile(url) } catch {
            NSAlert(error: error).runModal()
            return nil
        }
    }

    // MARK: - Playback (one sound at a time)

    private static var current: NSSound?
    private static var pending: [DispatchWorkItem] = []
    private static var fadeTimer: Timer?

    /// Plays an alert sound. `level` is the resolved volume (off / soft / loud).
    static func play(name: String?, for ended: Phase, level: SoundLevel, repeat rep: SoundRepeat = .once) {
        stop(fade: false)
        guard level != .off else { return }
        let resolved = name.flatMap(url(named:)) ?? url(named: defaultName(for: ended))
        guard let url = resolved, let sound = NSSound(contentsOf: url, byReference: true) else { return }
        let volume: Float = level == .loud ? 1.0 : 0.35
        sound.volume = volume
        current = sound

        switch rep {
        case .untilAct:
            sound.loops = true
            sound.play()
        case .once, .three:
            let plays = rep == .once ? 1 : 3
            let length = min(sound.duration, maxPlaySeconds)
            for i in 0..<plays {
                schedule(after: Double(i) * (length + 0.4)) {
                    sound.stop()
                    sound.volume = volume
                    sound.play()
                }
            }
            if sound.duration > maxPlaySeconds { // long file (e.g. a song): fade each play out at the cap
                for i in 0..<plays {
                    schedule(after: Double(i) * (length + 0.4) + maxPlaySeconds - 1.5) { fadeOut(over: 1.5, stopAfter: false) }
                }
            }
        }
    }

    /// Stops whatever is playing (gently by default). Called when the next session starts or the timer stops.
    static func stop(fade: Bool = true) {
        pending.forEach { $0.cancel() }
        pending = []
        guard current != nil else { return }
        if fade { fadeOut(over: 0.6, stopAfter: true) } else { fadeTimer?.invalidate(); current?.stop(); current = nil }
    }

    private static func fadeOut(over seconds: TimeInterval, stopAfter: Bool) {
        guard let sound = current else { return }
        fadeTimer?.invalidate()
        let start = sound.volume, steps = 20
        var i = 0
        let t = Timer(timeInterval: seconds / Double(steps), repeats: true) { timer in
            MainActor.assumeIsolated {
                i += 1
                sound.volume = start * Float(max(0, 1 - Double(i) / Double(steps)))
                if i >= steps {
                    timer.invalidate()
                    sound.stop()
                    if stopAfter, current === sound { current = nil }
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        fadeTimer = t
    }

    private static func schedule(after delay: TimeInterval, _ work: @escaping @MainActor () -> Void) {
        let item = DispatchWorkItem { MainActor.assumeIsolated { work() } }
        pending.append(item)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    /// Old call sites (General → test sound): the default sound once.
    static func play(for ended: Phase, level: SoundLevel) {
        play(name: nil, for: ended, level: level)
    }
}
