import AppKit

@MainActor
enum Sound {
    /// Plays when a phase reaches its planned time. Loud = full volume, repeated 3×.
    static func play(for ended: Phase, level: SoundLevel) {
        guard level != .off else { return }
        let name = ended == .work ? "Glass" : "Hero"
        guard let sound = NSSound(named: NSSound.Name(name)) else { return }
        sound.volume = level == .loud ? 1.0 : 0.35
        sound.play()
        if level == .loud {
            for delay in [1.2, 2.4] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    sound.stop()
                    sound.play()
                }
            }
        }
    }
}
