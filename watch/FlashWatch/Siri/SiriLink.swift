import AppIntents
import Foundation

/// How Siri's actions (SiriActions.swift, the same file as in Flash itself)
/// reach the Flash this watch uses. The watch runs them out of sight, with
/// no app open, so this keeps a link of its own.
@MainActor
final class WatchSiri: SiriFlash {
    static let shared = WatchSiri()
    private var flash = Flash()

    var siriBlocked: String? {
        // Paired, switched or signed out in the app since last time.
        flash = Flash()
        return flash.pairing == nil ? "Open Flash on the watch and pair it with your computer first." : nil
    }

    /// A locked watch runs no actions at all.
    var siriMayAnswer: Bool { true }

    func siriSend(_ words: String, chat: String) async throws -> String {
        if !chat.isEmpty {
            do {
                try await flash.send(words, to: chat)
                return chat
            } catch LinkError.refused(let why) where why.localizedCaseInsensitiveContains("not found") {
                // Deleted since: a new one.
            }
        }
        return try await flash.startChat(words)
    }

    func siriTurn(_ chat: String) async throws -> SiriTurn {
        let shown = try await flash.run { try await $0.command("chat-view", chat: chat) }["chat"]
        var turn = SiriTurn(working: shown["busy"].bool || shown["queued"].bool)
        let log = shown["log"].array
        let answered = Set(log.filter { $0["type"].string == "answered" }.map { $0["id"].string })
        if let ask = log.last(where: { $0["type"].string == "ask" }), !answered.contains(ask["id"].string) {
            turn.ask = ask["id"].string
            if !ask["own_screen"].bool { turn.asks = ask["say"].string }
        }
        // Only what came after their last words: never an older answer, when this one went wrong.
        for entry in log.reversed() {
            let text = Speaker.speakable(entry["text"].string)
            switch entry["type"].string {
            case "user": return turn
            case "assistant" where !text.isEmpty: turn.reply = text; return turn
            case "error" where turn.failed.isEmpty: turn.failed = text
            default: break
            }
        }
        return turn
    }

    func siriAnswer(_ ask: String, yes: Bool, chat: String) async throws { try await flash.answer(ask, yes: yes) }

    /// The watch looks in on Flash now and then, and taps once it is done.
    func siriLeave(_ chat: String) { Notes.schedule() }

    func siriStop(_ chat: String) async throws { try await flash.stop(chat) }

    func siriChats() async throws -> [SiriChat] {
        let rows: JSON
        do {
            rows = try await flash.run { try await $0.command("chats-brief") }["chats"]
        } catch LinkError.refused {
            // An older Flash, without that: the chats as the app lists them.
            await flash.refresh()
            return flash.chats.filter { !$0.incognito }.map {
                SiriChat(id: $0.id, title: $0.shownTitle, updated: Date(timeIntervalSince1970: $0.updated),
                         working: $0.busy)
            }
        }
        return rows.array.map { row in
            let title = row["title"].string
            return SiriChat(id: row["id"].string, title: title.isEmpty ? "New chat" : title,
                            reply: Speaker.speakable(row["reply"].string),
                            updated: Date(timeIntervalSince1970: row["updated"].double),
                            working: row["busy"].bool, needsYou: row["asks"].bool)
        }
    }

    func siriChatsToFind() async throws -> [SiriChat] { try await siriChats() }

    func siriOpen(chat: String) { NoteDelegate.shared.opened = chat }

    func siriSparks() async throws -> [SiriSpark] {
        try await flash.run { try await $0.command("sparks") }["sparks"].array.map(Spark.init)
            .map { SiriSpark(id: $0.id, name: $0.name, title: $0.title, doing: $0.activity) }
    }

    func siriTell(_ spark: String, _ words: String) async throws { try await flash.say(words, team: "dm-" + spark) }

    func siriBriefing() async throws -> [String] {
        try await flash.briefing().map { card in
            let head = [card["label"].string, card["who"].string].filter { !$0.isEmpty }.joined(separator: ", ")
            return head.isEmpty ? card["title"].string : "\(head): \(card["title"].string)"
        }
    }

    func siriFlows() async throws -> [(id: String, name: String)] {
        try await flash.run { try await $0.command("flows") }["flows"].array.map { ($0["id"].string, $0["name"].string) }
    }

    func siriRun(flow: String) async throws { try await flash.run { try await $0.command("flow-run", arg: flow) } }

    func siriMusic(_ action: String) async throws -> String {
        await flash.refreshPlaying()
        guard flash.playing != nil || !flash.ownMusic.isEmpty else { return "" }
        try await flash.musicDo(action == "play" ? "resume" : action)
        return flash.playing?.title ?? (action == "play" ? "it again" : "the next one")
    }
}

/// What went wrong, in the app's own words, said by Siri too.
extension LinkError: CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource { "\(errorDescription ?? "Flash couldn't do that.")" }
}
