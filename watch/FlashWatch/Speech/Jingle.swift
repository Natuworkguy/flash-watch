import AVFoundation
import Foundation
import WatchKit

/// The jingle a timer or alarm plays, the one chosen in Flash's settings.
/// The watch keeps a copy, fetched again whenever Flash says it changed,
/// and plays it over and over while something rings, tapping the wrist
/// with each play.
@MainActor
final class Jingle {
    static let shared = Jingle()

    private var player: AVAudioPlayer?
    private let tagKey = "jingleTag"
    private let kindKey = "jingleKind"

    /// Library/Sounds/flash-jingle.<kind>: kept there so a notification
    /// with the app closed can play it too.
    private static var folder: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Sounds", isDirectory: true)
    }

    nonisolated static var fileName: String? {
        guard let kind = UserDefaults.standard.string(forKey: "jingleKind") else { return nil }
        return "flash-jingle.\(kind)"
    }

    private var file: URL? {
        guard let name = Self.fileName else { return nil }
        return Self.folder?.appendingPathComponent(name)
    }

    /// Fetches the jingle when Flash's TAG differs from the one kept.
    func follow(_ tag: String, flash: Flash) {
        guard !tag.isEmpty, tag != UserDefaults.standard.string(forKey: tagKey) else { return }
        Task {
            guard let got = try? await flash.jingle() else { return }
            save(got.audio, kind: got.kind, tag: tag)
        }
    }

    private func save(_ audio: Data, kind: String, tag: String) {
        guard let folder = Self.folder, !audio.isEmpty else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let old = file { try? FileManager.default.removeItem(at: old) }
        let safe = ["wav", "mp3", "m4a", "aiff", "aif", "caf"].contains(kind) ? kind : "wav"
        let target = folder.appendingPathComponent("flash-jingle.\(safe)")
        guard (try? audio.write(to: target, options: .atomic)) != nil else { return }
        UserDefaults.standard.set(safe, forKey: kindKey)
        UserDefaults.standard.set(tag, forKey: tagKey)
    }

    /// Plays it once, out of the watch's speaker, with a tap on the wrist;
    /// how long it lasts. With no jingle kept, the tap alone.
    @discardableResult
    func playOnce() -> TimeInterval {
        WKInterfaceDevice.current().play(.notification)
        guard UserDefaults.standard.object(forKey: Prefs.timerJingle) as? Bool ?? true,
              let file, let next = try? AVAudioPlayer(contentsOf: file) else { return 0 }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        player?.stop()
        player = next
        next.play()
        return next.duration
    }

    func stop() {
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
