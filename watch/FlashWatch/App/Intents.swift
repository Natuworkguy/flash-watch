import AppIntents
import Foundation

// Flash's own actions, usable from anywhere on the watch: said out loud
// to the watch ("Ask Flash", "Talk to Flash"), in the Shortcuts app, and
// on an Ultra's Action button (Settings, Action Button, Shortcut).

/// A question to Flash, and its reply, said out loud by the watch. A new
/// chat on the computer holds both.
struct AskFlashIntent: AppIntent {
    static var title: LocalizedStringResource = "Ask Flash"
    static var description = IntentDescription("Asks Flash on your computer, and says its reply.")

    @Parameter(title: "Question", requestValueDialog: "What should I ask Flash?")
    var question: String

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let flash = Flash()
        guard flash.pairing != nil else {
            return .result(value: "", dialog: "Open Flash on the watch and pair it with your computer first.")
        }
        do {
            let id = try await flash.startChat(question)
            let reply = try await flash.reply(in: id, within: .seconds(25))
            guard let reply else {
                return .result(value: "",
                               dialog: "Flash is still working on it. The watch taps you when it answers.")
            }
            let said = Speaker.speakable(reply)
            return .result(value: said, dialog: IntentDialog(stringLiteral: said))
        } catch {
            return .result(value: "", dialog: IntentDialog(stringLiteral: error.localizedDescription))
        }
    }
}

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

/// A timer of Flash's: it rings on the watch and everywhere else Flash is.
struct FlashTimerIntent: AppIntent {
    static var title: LocalizedStringResource = "Start a Flash Timer"
    static var description = IntentDescription("Starts one of Flash's timers, which rings everywhere Flash is.")

    @Parameter(title: "Minutes", default: 5, inclusiveRange: (1, 600))
    var minutes: Int

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let flash = Flash()
        guard flash.pairing != nil else {
            return .result(dialog: "Open Flash on the watch and pair it with your computer first.")
        }
        do {
            try await flash.clockAct("timer", ["length": "\(minutes * 60)s"])
            return .result(dialog: IntentDialog(stringLiteral: minutes == 1
                ? "A 1 minute timer is on." : "A \(minutes) minute timer is on."))
        } catch {
            return .result(dialog: IntentDialog(stringLiteral: error.localizedDescription))
        }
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
        guard let now = flash.playing else {
            return .result(dialog: "Nothing is playing on your computer.")
        }
        do {
            try await flash.musicDo(now.paused ? "resume" : "pause")
            return .result(dialog: IntentDialog(stringLiteral: now.paused ? "Playing." : "Paused."))
        } catch {
            return .result(dialog: IntentDialog(stringLiteral: error.localizedDescription))
        }
    }
}

/// What the watch knows to listen for, with nothing to set up.
struct FlashShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskFlashIntent(),
                    phrases: ["Ask \(.applicationName)", "Ask \(.applicationName) something"],
                    shortTitle: "Ask Flash", systemImageName: "bubble.left.and.text.bubble.right")
        AppShortcut(intent: TalkToFlashIntent(),
                    phrases: ["Talk to \(.applicationName)", "Open \(.applicationName) listening"],
                    shortTitle: "Talk to Flash", systemImageName: "waveform")
        AppShortcut(intent: FlashTimerIntent(),
                    phrases: ["Start a \(.applicationName) timer"],
                    shortTitle: "Flash timer", systemImageName: "timer")
        AppShortcut(intent: FlashPlayPauseIntent(),
                    phrases: ["Pause \(.applicationName) music", "Play \(.applicationName) music"],
                    shortTitle: "Play or pause", systemImageName: "playpause.fill")
    }
}
