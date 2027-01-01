import AppIntents
import Foundation

// Flash's own actions, usable from anywhere on the watch: said out loud
// to Siri ("Ask Flash", "Is Flash done"), in the Shortcuts app, and on an
// Ultra's Action button (Settings, Action Button, Shortcut). Those the
// iPhone and the Mac have too are in Siri/SiriActions.swift.

/// Flash opens, already listening: say it, and it starts a chat.
struct TalkToFlashIntent: AppIntent {
    static var title: LocalizedStringResource = "Talk to Flash"
    static var description = IntentDescription("Opens Flash listening, for a new chat by voice.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        Launch.shared.talk = true
        return .result()
    }
}

/// Plays or pauses what plays on the computer.
struct FlashPlayPauseIntent: AppIntent {
    static var title: LocalizedStringResource = "Play or Pause Flash's Music"
    static var description = IntentDescription("Pauses what plays on your computer, or plays it again.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let flash = Flash()
        guard flash.pairing != nil else {
            return .result(dialog: "Open Flash on the watch and pair it with your computer first.")
        }
        await flash.refreshPlaying()
        // Flash's own music answers too while the player is off.
        guard flash.playing != nil || !flash.ownMusic.isEmpty else {
            return .result(dialog: "Nothing is playing on your computer.")
        }
        let paused = flash.playing?.paused ?? (flash.ownMusic == "paused")
        do {
            try await flash.musicDo(paused ? "resume" : "pause")
            return .result(dialog: IntentDialog(stringLiteral: paused ? "Playing." : "Paused."))
        } catch {
            return .result(dialog: IntentDialog(stringLiteral: error.localizedDescription))
        }
    }
}

/// What Siri knows to listen for, with nothing to set up.
struct FlashShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskFlashIntent(),
                    phrases: ["Ask \(.applicationName)", "Ask \(.applicationName) something",
                              "Tell \(.applicationName) something", "Have \(.applicationName) do something"],
                    shortTitle: "Ask Flash", systemImageName: "bubble.left.and.text.bubble.right")
        AppShortcut(intent: TalkToFlashIntent(),
                    phrases: ["Talk to \(.applicationName)", "Talk with \(.applicationName)",
                              "Open \(.applicationName) listening"],
                    shortTitle: "Talk to Flash", systemImageName: "waveform")
        AppShortcut(intent: CheckFlashIntent(),
                    phrases: ["Is \(.applicationName) done", "What is \(.applicationName) doing",
                              "Check on \(.applicationName)"],
                    shortTitle: "Is it done?", systemImageName: "checkmark.circle")
        AppShortcut(intent: StopFlashIntent(),
                    phrases: ["Stop \(.applicationName)"],
                    shortTitle: "Stop Flash", systemImageName: "stop.circle")
        AppShortcut(intent: TellSparkIntent(),
                    phrases: ["Tell \(\.$spark) in \(.applicationName)", "Message \(\.$spark) in \(.applicationName)"],
                    shortTitle: "Tell a spark", systemImageName: "sparkle")
        AppShortcut(intent: GetBriefingIntent(),
                    phrases: ["Get my \(.applicationName) briefing", "What's new in \(.applicationName)"],
                    shortTitle: "Briefing", systemImageName: "newspaper")
        AppShortcut(intent: RunFlowIntent(),
                    phrases: ["Run \(\.$flow) in \(.applicationName)"],
                    shortTitle: "Run a flow", systemImageName: "arrow.triangle.branch")
        AppShortcut(intent: FlashMusicIntent(),
                    phrases: ["\(\.$action) \(.applicationName) music"],
                    shortTitle: "Play or pause", systemImageName: "playpause.fill")
    }
}
