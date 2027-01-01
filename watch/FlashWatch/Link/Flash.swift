import SwiftUI
import UserNotifications
import WatchKit
import WidgetKit

/// Flash on the computer, as this watch knows it: whether it is paired,
/// the chats, the sparks and their teams, and everything it can ask.
@MainActor
final class Flash: ObservableObject {
    /// The computer the watch talks to now: one of SERVERS.
    @Published private(set) var pairing: Pairing?
    /// Every computer this watch is paired with.
    @Published private(set) var servers: [Pairing] = []
    @Published private(set) var chats: [ChatItem] = []
    @Published private(set) var sparks: [Spark] = []
    @Published private(set) var teams: [Team] = []
    @Published private(set) var projects: [Project] = []
    /// Flash's own permission mode: what a new chat goes by.
    @Published private(set) var mode: Mode = .ask
    /// Whether UltraAuto is turned on in Flash's settings.
    @Published private(set) var ultraAllowed = false
    @Published private(set) var loaded = false
    /// What Flash last offered to pick from, once something asked.
    @Published private(set) var modelChoices: ModelChoices?
    /// Flash's timers and alarms, kept for the widget too.
    @Published private(set) var clock = ClockSnapshot.load()
    /// Whether Flash has told the clock since the app opened. What was
    /// saved before may ring no more, so it rings nothing until then.
    @Published private(set) var clockHeard = false
    /// What plays on the computer now, if anything.
    @Published private(set) var playing: NowPlaying?
    /// What Flash lets a player show: "all", "own" (only what it plays
    /// itself) or "off".
    @Published private(set) var playerShows = "all"
    /// Whether Flash itself plays something, shown or not: "playing",
    /// "paused" or "".
    private(set) var ownMusic = ""
    /// Why the last refresh failed, while it keeps failing.
    @Published var problem: String?
    /// Said on the pairing screen when the computer signed this watch out.
    @Published var signedOutNote: String?
    /// The chat open on the watch now: its replies need no notification.
    var onScreen = ""

    init() {
        if let kept = Keychain.read("servers"),
           let found = try? JSONDecoder().decode([Pairing].self, from: Data(kept.utf8)) {
            servers = found
        } else if let address = Keychain.read("address"), let key = Keychain.read("key"),
                  !address.isEmpty, !key.isEmpty {
            // Paired before a watch could have several: that one, kept.
            let all = (Keychain.read("addresses") ?? "").split(separator: "\n").map(String.init)
            servers = [Pairing(address: address, addresses: all.isEmpty ? [address] : all, key: key)]
            keep()
            Keychain.write(nil, for: "key")
            Keychain.write(nil, for: "addresses")
        }
        let current = Keychain.read("current")
        pairing = servers.first { $0.id == current } ?? servers.first
    }

    #if DEBUG
    /// Made-up chats, sparks and projects, for the screenshots CI takes.
    func showDemo() {
        let now = Date().timeIntervalSince1970
        func chat(_ id: String, _ title: String, project: String = "", busy: Bool = false,
                  ago: Double, incognito: Bool = false) -> ChatItem {
            ChatItem(JSON(any: ["id": id, "title": title, "busy": busy, "project": project,
                                "updated": now - ago, "incognito": incognito] as [String: Any]))
        }
        projects = [Project(id: "p1", name: "Open Road"), Project(id: "p2", name: "Website")]
        chats = [
            chat("c1", "Fix the car paint shader", project: "p1", busy: true, ago: 20),
            chat("c2", "Plan the weekend", ago: 600, incognito: true),
            chat("c3", "Landing page copy", project: "p2", ago: 3600),
            chat("c4", "Wet street reflections", project: "p1", ago: 7200),
        ]
        var scout = Spark(JSON(any: ["id": "s1", "name": "Scout", "colour": "#d97757",
                                     "status": "idle", "activity": "Read 12 new emails"] as [String: Any]))
        scout.answering = UserDefaults.standard.bool(forKey: "FlashDemoWorking")
        sparks = [scout]
        mode = .careful
        ultraAllowed = false
        loaded = true
    }
    #endif

    // Pairing --------------------------------------------------------

    func pair(address typed: String, code typedCode: String) async throws {
        // Several may be typed, split by commas: each is tried in turn
        // until one answers, and all of them are kept.
        let typedAll = try typed.split(separator: ",").map { try FlashClient.normalized(String($0)) }
        guard !typedAll.isEmpty else { throw LinkError.badAddress }
        let code = try FlashClient.code(typedCode)
        var address = typedAll[0]
        var key = ""
        for (index, candidate) in typedAll.enumerated() {
            do {
                key = try await FlashClient(base: candidate, timeout: typedAll.count > 1 ? 4 : 10)
                    .pair(code: code, name: Self.deviceName)
                address = candidate
                break
            } catch LinkError.unreachable where index < typedAll.count - 1 {
                continue
            }
        }
        signedOutNote = nil
        // Paired again with one it knew: that one, with its new key.
        var found = servers.first { $0.addresses.contains(address) }
            ?? Pairing(address: address, addresses: typedAll, key: key)
        found.address = address
        for other in typedAll where !found.addresses.contains(other) { found.addresses.append(other) }
        found.key = key
        save(found)
        use(found.id)
        await syncAddresses(force: true)
        await refresh()
    }

    /// Talks to the computer ID from now on.
    func use(_ id: String) {
        guard let found = servers.first(where: { $0.id == id }) else { return }
        if found.id != pairing?.id {
            clear()
            syncedAt = .distantPast
            lastTunnelHint = nil
            answeredAt = .distantPast
        }
        pairing = found
        Keychain.write(found.id, for: "current")
    }

    /// What the watch calls a computer: where it is reached.
    static func label(_ server: Pairing) -> String {
        FlashClient.hostOf(server.addresses.first(where: FlashClient.isLocal) ?? server.address)
    }

    /// What the computer lists this watch as, until it is renamed there:
    /// a simulator says so, to tell it from the watch on your wrist.
    static var deviceName: String {
        let name = WKInterfaceDevice.current().name
        #if targetEnvironment(simulator)
        return "\(name) (Simulator)"
        #else
        return name
        #endif
    }

    /// Forgets the computer in use (or ID), and talks to the next one
    /// paired, if there is one.
    func unpair(_ id: String? = nil, note: String? = nil) {
        guard let gone = id ?? pairing?.id else { return }
        servers.removeAll { $0.id == gone }
        keep()
        Notes.forget(gone)
        guard gone == pairing?.id else { return }
        clear()
        WristAlarm.shared.clear()
        pairing = nil
        signedOutNote = note
        if let next = servers.first { use(next.id) } else { Keychain.write(nil, for: "current") }
    }

    private func clear() {
        chats = []
        sparks = []
        teams = []
        projects = []
        loaded = false
        problem = nil
    }

    /// The address it was paired with, to offer again when pairing anew.
    var lastAddress: String { pairing?.address ?? Keychain.read("address") ?? "" }

    private func save(_ found: Pairing) {
        Keychain.write(found.address, for: "address")
        if let at = servers.firstIndex(where: { $0.id == found.id }) {
            servers[at] = found
        } else {
            servers.append(found)
        }
        keep()
        // A request that ends after a switch updates its own computer only.
        if found.id == pairing?.id { pairing = found }
    }

    private func keep() {
        let data = (try? JSONEncoder().encode(servers)) ?? Data()
        Keychain.write(servers.isEmpty ? nil : String(decoding: data, as: UTF8.self), for: "servers")
    }

    /// Runs WORK against the address that answered last, then the others:
    /// on the Wi-Fi at home, through the public link away from it. Signs
    /// out if the computer no longer knows this watch.
    @discardableResult
    func run<T>(_ work: (FlashClient) async throws -> T) async throws -> T {
        guard let pairing else { throw LinkError.signedOut }
        let order = FlashClient.routeOrder(pairing)
        var failed: Error = LinkError.unreachable(FlashClient.displayAddress(pairing.address))
        var tunnelFailure: Error?
        var signedOutRoutes = 0
        // With others to fall back on, each address gets a quick knock
        // first, so one that never answers (a VPN's, an old Wi-Fi's) costs
        // seconds, not the full wait. The one that just answered skips it.
        let fresh = Date().timeIntervalSince(answeredAt) < 60
        for address in order {
            do {
                if order.count > 1, !(fresh && address == pairing.address) {
                    do {
                        try await FlashClient(base: address, key: pairing.key,
                                              timeout: FlashClient.probeTimeout(address, tunnel: pairing.tunnelAddress))
                            .probe()
                    } catch LinkError.refused(let why) {
                        // An old route can answer with a proxy error. It
                        // has not executed work; try the other routes.
                        failed = LinkError.refused(why)
                        if address == pairing.tunnelAddress { tunnelFailure = failed }
                        continue
                    }
                }
                let result = try await work(FlashClient(base: address, key: pairing.key))
                answeredAt = Date()
                if address != self.pairing?.address, var now = self.pairing, now.id == pairing.id {
                    now.address = address
                    save(now)
                    // The one tried first did not answer: Flash, through the
                    // one that did, says where it is now. Its Wi-Fi address
                    // may simply have changed.
                    if !syncing { Task { await syncAddresses(force: true) } }
                }
                return result
            } catch LinkError.unreachable(let host) {
                failed = LinkError.unreachable(host)
                if address == pairing.tunnelAddress { tunnelFailure = failed }
                continue
            } catch LinkError.signedOut {
                // A saved address might now point at another Flash. Keep
                // the pairing if another route still works or is offline.
                signedOutRoutes += 1
                failed = LinkError.signedOut
                if address == pairing.tunnelAddress { tunnelFailure = failed }
                continue
            }
        }
        if !order.isEmpty, signedOutRoutes == order.count {
            unpair(pairing.id, note: LinkError.signedOut.errorDescription)
            throw LinkError.signedOut
        }
        if signedOutRoutes > 0 {
            throw LinkError.refused("A saved address turned the watch away. Pairing was kept; try checking the tunnel.")
        }
        throw tunnelFailure ?? failed
    }

    // Addresses ------------------------------------------------------

    private var syncedAt = Date.distantPast
    private var lastTunnelHint: String?
    /// When the address tried first last answered.
    private var answeredAt = Date.distantPast
    private var syncing = false

    /// The public link, while the computer has one on.
    var publicAddress: String? { pairing?.tunnelAddress }

    /// Asks Flash where it can be reached now, so the public link (a new
    /// one each time the tunnel starts) never has to be typed. Addresses
    /// on the Wi-Fi stay, even while the computer is off it; a public
    /// link that ended goes.
    ///
    /// Never a problem to show: away from home the Wi-Fi address cannot
    /// answer, and that is as it should be.
    func syncAddresses(force: Bool = false) async {
        let updateAddresses = UserDefaults.standard.object(forKey: "updateComputerAddresses") as? Bool ?? true
        guard updateAddresses, pairing != nil, !syncing, force || Date().timeIntervalSince(syncedAt) > 60 else { return }
        syncing = true
        defer { syncing = false }
        syncedAt = Date()
        let asked = pairing?.id
        guard let told = try? await run({ try await $0.command("addresses") }),
              var now = pairing, now.id == asked else { return }
        let found = told["addresses"].array.map(\.string).filter { !$0.isEmpty }
        let previous = now.tunnelAddress
        if told.object.keys.contains("tunnel_address") {
            let address = told["tunnel_address"].string
            now.tunnelAddress = address.isEmpty ? nil : address
        }
        // Where Flash says it is now comes first, in its order; the ones
        // known before are kept after them, since one that failed once (on
        // another network, say) may answer again. Twelve at most.
        var all: [String] = []
        for address in found + now.addresses where !all.contains(address) {
            // Old Flash-managed links may expire or turn off. Don't
            // silently drop manually entered routes, including Funnel.
            if address == previous && address != now.tunnelAddress && !found.contains(address) { continue }
            all.append(address)
        }
        all = Array(all.prefix(12))
        // Wi-Fi first: at home it is the quicker way.
        all = all.filter(FlashClient.isLocal)
            + all.filter { $0 == now.tunnelAddress }
            + all.filter { !FlashClient.isLocal($0) && $0 != now.tunnelAddress }
        guard !all.isEmpty else { return }
        now.addresses = all
        if !all.contains(now.address) { now.address = all[0] }
        save(now)

        // Back home on the public link: the Wi-Fi again, once it answers.
        if !FlashClient.isLocal(now.address), let home = all.first(where: FlashClient.isLocal),
           (try? await FlashClient(base: home, key: now.key, timeout: 3).get("/api/state?lite=1")) != nil,
           var back = pairing, back.id == now.id {
            back.address = home
            save(back)
        }
    }

    /// Test ONLY the public address, even when a local route works. This
    /// distinguishes successful LAN traffic from a working internet route.
    func checkPublicLink() async throws -> String {
        guard let now = pairing, let address = now.tunnelAddress else {
            throw LinkError.refused("No public tunnel saved. Turn Wi-Fi on and tap Reach from anywhere.")
        }
        try await FlashClient(base: address, key: now.key, timeout: 20).probe()
        guard var updated = pairing, updated.id == now.id, updated.tunnelAddress == address else {
            throw LinkError.refused("The computer or tunnel changed. Test it again.")
        }
        updated.address = address
        answeredAt = Date()
        save(updated)
        return FlashClient.displayAddress(address)
    }

    /// Turns the computer's tunnel off; its address is dropped once Flash
    /// stops listing it.
    func closePublicLink() async throws {
        _ = try await run { try await $0.command("tunnel", arg: "off") }
        // Its address stops working now: forget every address that isn't
        // on the Wi-Fi or Flash's own, then learn the rest again.
        let own = try? await run { try await $0.command("addresses") }
        let still = Set((own?["addresses"].array ?? []).map(\.string))
        if var now = pairing {
            let previous = now.tunnelAddress
            let kept = now.addresses.filter { $0 != previous || still.contains($0) }
            now.tunnelAddress = nil
            if !kept.isEmpty {
                now.addresses = kept
                if !kept.contains(now.address) { now.address = kept[0] }
            }
            save(now)
        }
        await syncAddresses(force: true)
    }

    /// Turns on the computer's tunnel, if it is not on, and learns its
    /// address: Flash from anywhere, with nothing to type.
    func openPublicLink() async throws {
        var info = try await run { try await $0.command("tunnel") }
        if info["tunnel"]["state"].string != "on" {
            let installed = info["services"].array
                .filter { $0["installed"].bool }
                .map { $0["name"].string }
            let last = info["tunnel"]["service"].string
            guard let service = installed.contains(last) ? last : installed.first else {
                throw LinkError.refused(
                    "Your computer needs a tunnel program first. In Flash, open Settings and find \"Open from anywhere\".")
            }
            // Starting one takes a while: it waits until Flash answers
            // through it.
            info = try await run { try await $0.slow.command("tunnel", arg: service) }
        }
        if info["tunnel"]["state"].string == "on",
           let address = try? FlashClient.normalized(info["tunnel"]["url"].string),
           address.hasPrefix("https://"), var now = pairing {
            now.tunnelAddress = address
            if !now.addresses.contains(address) { now.addresses.append(address) }
            save(now)
        }
        await syncAddresses(force: true)
        guard publicAddress != nil else {
            throw LinkError.refused("The tunnel started, but Flash didn't say its address. Try again.")
        }
        _ = try await checkPublicLink()
    }

    // The lists ------------------------------------------------------

    func refresh() async {
        guard let asked = pairing?.id else { return }
        do {
            let state = try await run { try await $0.get("/api/state?lite=1") }
            // The host can open a tunnel while this Watch is on Wi-Fi.
            // Learn the exact, possibly non-default HTTPS port on the
            // next state refresh, not up to a minute after Wi-Fi drops.
            if pairing?.id == asked, let hint = FlashClient.tunnelHint(state),
               hint != lastTunnelHint {
                lastTunnelHint = hint
                if hint != (pairing?.tunnelAddress ?? "") {
                    await syncAddresses(force: true)
                }
            }
            // Don't spend another full round of route timeouts on the
            // address list if the actual state request couldn't get through.
            await syncAddresses()
            let roster = try await run { try await $0.command("sparks") }
            let teamOf = Dictionary(
                roster["sparks"].array.map { ($0["id"].string, $0["team"].string) },
                uniquingKeysWith: { first, _ in first })
            // Switched to another computer meanwhile: these are not its.
            guard pairing?.id == asked else { return }

            let newChats = state["chats"].array.map(ChatItem.init)
                .filter { !$0.id.isEmpty }
                .sorted { ($0.pinned ? 1 : 0, $0.updated) > ($1.pinned ? 1 : 0, $1.updated) }
            let newSparks = state["sparks"].array.map {
                var spark = Spark($0)
                spark.team = teamOf[spark.id] ?? ""
                return spark
            }
            let newTeams = roster["teams"].array.map(Team.init)
            let newProjects = state["projects"].array.map(Project.init)
                .filter { !$0.id.isEmpty }
            let newMode = Mode(rawValue: state["status"]["mode"].string) ?? .ask
            let newUltra = state["status"]["ultra_allowed"].bool
            // Set only what changed: every set redraws what shows it, every
            // few seconds, on a watch.
            if newChats != chats { chats = newChats }
            if newSparks != sparks { sparks = newSparks }
            if newTeams != teams { teams = newTeams }
            if newProjects != projects { projects = newProjects }
            if newMode != mode { mode = newMode }
            if newUltra != ultraAllowed { ultraAllowed = newUltra }
            Companion.keep(self)
            if problem != nil { problem = nil }
            if !loaded { loaded = true }
            await refreshClock()
            await refreshPlaying()
            await refreshWidgets()
        } catch LinkError.unreachable(let detail) {
            // Keep the important endpoint/error rather than just saying
            // offline; otherwise nobody can distinguish TLS from cellular.
            let said = pairing?.tunnelAddress == nil
                ? "Can't reach your computer right now."
                : "Can't reach Flash: \(detail)."
            if pairing != nil, problem != said { problem = said }
        } catch {
            if pairing != nil, problem != error.localizedDescription { problem = error.localizedDescription }
        }
    }

    func spark(_ id: String) -> Spark? { sparks.first { $0.id == id } }
    func project(_ id: String) -> Project? { projects.first { $0.id == id } }
    func team(_ id: String) -> Team? { teams.first { $0.id == id } }

    // Chats ----------------------------------------------------------

    func chat(_ id: String) async throws -> ChatDetail {
        let shown = try await run { try await $0.command("chat-view", chat: id) }
        return ChatDetail(shown["chat"])
    }

    /// The reply CHAT gives to what was just sent, once its turn ends; nil
    /// if it is still working after WAIT.
    func reply(in chat: String, within wait: Duration) async throws -> String? {
        let clock = ContinuousClock()
        let deadline = clock.now + wait
        // A moment for the turn to start, so "not busy" means done.
        try? await Task.sleep(for: .seconds(1.5))
        while clock.now < deadline {
            let shown = try await self.chat(chat)
            if !shown.item.busy {
                let last = shown.log.last(where: { ["assistant", "user", "error"].contains($0["type"].string) })
                let kind = last?["type"].string ?? ""
                let text = last?["text"].string ?? ""
                if kind == "assistant" { return text }
                if kind == "error" { throw LinkError.refused(text.isEmpty ? "Flash ran into a problem." : text) }
            }
            try? await Task.sleep(for: .seconds(1))
        }
        return nil
    }

    /// CHAT's own permission mode, from now on.
    func setMode(_ chosen: Mode, chat id: String) async throws {
        _ = try await run { try await $0.command("chat-mode", arg: chosen.rawValue, chat: id) }
    }

    // Models ---------------------------------------------------------

    /// Every model Flash offers, its default, the pinned ones and which
    /// providers are accounts of one service.
    @discardableResult
    func models() async throws -> ModelChoices {
        let answer = try await run { try await $0.slow.command("model") }
        let found = ModelChoices(answer)
        if found != modelChoices { modelChoices = found }
        return found
    }

    /// The model new chats from the watch start on: the one picked in
    /// Settings while Flash still offers it, else "" (Flash's default).
    var newChatModel: String {
        let saved = UserDefaults.standard.string(forKey: Prefs.newChatModel) ?? ""
        guard !saved.isEmpty, let offered = modelChoices, !offered.all.isEmpty else { return saved }
        return offered.offers(saved) ? saved : ""
    }

    /// A new chat, with a spark when SPARK is one, and TEXT sent in it.
    /// It works in PROJECT when one is given, is kept off the record
    /// when PRIVATE, and goes by MODE when that is not Flash's own. It
    /// uses MODEL when given ("" for Flash's default), else the one
    /// Settings picks for new chats; a spark's chat goes by the spark's.
    func startChat(_ text: String, spark: String = "", project: String = "",
                   incognito secret: Bool = false, mode chosen: Mode? = nil,
                   model picked: String? = nil) async throws -> String {
        var extra: [String: Any] = ["spark": spark]
        if !project.isEmpty { extra["project"] = project }
        if secret { extra["incognito"] = true }
        let made = try await run { try await $0.command("new", extra) }
        let id = made["chat"].string
        guard !id.isEmpty else { throw LinkError.refused("Flash didn't start the chat. Try again.") }
        // Set before the first message, so the first reply goes by them.
        if let chosen, chosen != mode {
            try await run { try await $0.command("chat-mode", arg: chosen.rawValue, chat: id) }
        }
        // A saved pick is checked against what Flash offers, so a model
        // that's gone (an account signed out) never breaks the chat.
        if picked == nil, spark.isEmpty, modelChoices == nil,
           !(UserDefaults.standard.string(forKey: Prefs.newChatModel) ?? "").isEmpty {
            _ = try? await models()
        }
        let model = picked ?? (spark.isEmpty ? newChatModel : "")
        if !model.isEmpty {
            try await run { try await $0.command("chat-model", arg: model, chat: id) }
        }
        try await send(text, to: id)
        return id
    }

    func send(_ text: String, to chat: String) async throws {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty else { return }
        // Sent as spoken, Flash keeps its reply short and plain: what a
        // watch can show, and read aloud.
        let short = UserDefaults.standard.object(forKey: Prefs.shortReplies) as? Bool ?? true
        try await run { try await $0.post("/api/send", ["chat": chat, "text": said, "voice": short]) }
        Task { await refresh() }
    }

    func answer(_ ask: String, yes: Bool) async throws {
        try await run { try await $0.post("/api/answer", ["id": ask, "answer": yes ? "y" : "n"]) }
    }

    func stop(_ chat: String) async throws {
        try await run { try await $0.command("stop", chat: chat) }
    }

    func pin(_ chat: String, _ on: Bool) async throws {
        try await run { try await $0.command("pin", arg: on ? "on" : "off", chat: chat) }
        await refresh()
    }

    // Sparks ---------------------------------------------------------

    /// spark-run, spark-pause, spark-resume, spark-approve, spark-deny.
    func sparkDo(_ what: String, _ id: String) async throws {
        try await run { try await $0.command("spark-\(what)", arg: id) }
        await refresh()
    }

    // Team chats -----------------------------------------------------

    /// The entries after SINCE, those before it changed since, and who
    /// is typing. Reading it while it is on screen marks it read.
    func teamChat(_ team: String, since: Int) async throws -> JSON {
        try await run { try await $0.command("team-chat", arg: team, ["since": since, "read": true]) }
    }

    func say(_ text: String, team: String, replyTo: Int = 0) async throws {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty else { return }
        try await run {
            try await $0.command("team-chat-say", arg: team, ["text": said, "reply_to": replyTo])
        }
    }

    func react(_ emoji: String, to entry: Int, team: String) async throws {
        try await run {
            try await $0.command("team-chat-react", arg: team, ["id": entry, "emoji": emoji])
        }
    }

    // Calls ----------------------------------------------------------

    /// Sparks' calls to you ringing now.
    func rings() async throws -> [Ring] {
        try await run { try await $0.command("team-chat-ringing") }["rings"].array
            .map(Ring.init).filter { !$0.call.isEmpty }
    }

    /// This watch, as the device a call is on: another can take it over.
    static let callHolder = "watch:" + UUID().uuidString.prefix(8).lowercased()

    /// A call to the spark or team TEAM: its id.
    func startCall(_ team: String) async throws -> String {
        let made = try await run {
            try await $0.command("team-chat-call", arg: team, ["holder": Self.callHolder])
        }
        return made["entry"]["call"].string
    }

    /// One step of a call: beat, connected, answer, decline, end or cancel.
    /// The call as it stands after.
    @discardableResult
    func callStep(_ step: String, call: String, team: String) async throws -> JSON {
        try await run {
            try await $0.command("team-chat-call", arg: team,
                                 ["step": step, "call": call, "holder": Self.callHolder])
        }["entry"]
    }

    /// TEXT said on the call CALL: the entry it made.
    func sayOnCall(_ text: String, call: String, team: String, hidden: Bool = false) async throws -> Int {
        let said = try await run {
            try await $0.command("team-chat-say", arg: team,
                                 ["text": text, "call": call, "hidden": hidden])
        }
        return said["entry"]["id"].int
    }

    /// A team chat read without marking it read: what a call listens to.
    func peekTeamChat(_ team: String, since: Int) async throws -> JSON {
        try await run { try await $0.command("team-chat", arg: team, ["since": since, "read": false]) }
    }

    // Notes and the briefing ------------------------------------------

    /// What Flash had to tell since note SINCE: replies, questions, its
    /// notifications, mentions.
    // Timers and alarms ---------------------------------------------

    /// Flash's clock as it stands; the widget and the notifications that
    /// ring with the app closed follow it.
    func refreshClock() async {
        guard let answer = try? await run({ try await $0.command("clock") }) else { return }
        take(answer)
    }

    /// One of: timer (length, label), alarm (at, days, label), stop,
    /// snooze, pause, resume, cancel, add_time (id, length), on, off (id).
    func clockAct(_ action: String, _ extra: [String: Any] = [:]) async throws {
        let answer = try await run { try await $0.command("clock-act", arg: action, extra) }
        take(answer)
    }

    /// Whether Flash says an iPhone rings its timers and alarms as its own
    /// alarms, whose alert comes to this watch.
    @Published private(set) var phoneRings = false
    /// When Flash last answered about the clock.
    private(set) var clockAnsweredAt = Date.distantPast
    private var ringsSetFor: (covered: String?, left: Bool)?

    /// The ringing left to the iPhone (Settings, Timers and alarms).
    var leftToPhone: Bool { phoneRings && UserDefaults.standard.bool(forKey: Prefs.leaveToPhone) }

    private func take(_ answer: JSON) {
        let skew = answer["now"].double > 0 ? Date().timeIntervalSince1970 - answer["now"].double : 0
        let at = { (secs: Double) -> Date? in secs > 0 ? Date(timeIntervalSince1970: secs + skew) : nil }
        let items = answer["items"].array.map { j -> ClockEntry in
            ClockEntry(id: j["id"].string, kind: j["kind"].string, title: j["title"].string,
                       length: j["length"].double,
                       ends: j["kind"].string == "timer" && !j["paused"].bool ? at(j["ends"].double) : nil,
                       remaining: j["remaining"].double, paused: j["paused"].bool,
                       ringing: at(j["ringing"].double), time: j["time"].string,
                       repeatText: j["repeat"].string, on: j["on"].bool || j["kind"].string == "timer",
                       due: at(j["due"].double))
        }
        let next = ClockSnapshot(items: items, saved: .now)
        clockAnsweredAt = Date()
        if !clockHeard { clockHeard = true }
        let phone = answer["ringers"].array.contains { $0["kind"].string == "system" }
        if phone != phoneRings { phoneRings = phone }
        WristAlarm.shared.heard(items)
        // The next one as the watch's own alarm, unless the iPhone rings them.
        let left = leftToPhone
        let covered: String?
        if left {
            WristAlarm.shared.clear()
            covered = nil
        } else {
            covered = WristAlarm.shared.plan(items, flash: self)
        }
        let same = ringsSetFor.map { $0.covered == covered && $0.left == left } ?? false
        if next.items == clock.items && same { return }
        ringsSetFor = (covered, left)
        let wasRinging = Set(clock.ringing.map(\.id))
        clock = next
        next.save()
        Self.scheduleRings(left ? [] : items, covered: covered)
        if !left, !Set(next.ringing.map(\.id)).subtracting(wasRinging).isEmpty {
            WKInterfaceDevice.current().play(.notification)
        }
    }

    /// The notification for ID, once the watch's own alarm rings it.
    static func takeBackRing(_ id: String) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["clock.\(id)"])
    }

    /// A notification at each one's time, so the wrist taps even with the
    /// app closed; replaced whenever the clock changes.
    static func scheduleRings(_ items: [ClockEntry], covered: String? = nil) {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            let old = pending.map(\.identifier).filter { $0.hasPrefix("clock.") }
            center.removePendingNotificationRequests(withIdentifiers: old)
            for item in items where item.ringing == nil {
                guard let due = item.due, due.timeIntervalSinceNow > 1 else { continue }
                let content = UNMutableNotificationContent()
                content.title = item.title
                content.body = item.isTimer ? "Time's up." : "It's \(item.time)."
                // The watch's own alarm sound and taps, with Stop and Snooze on it (Notes.clockCategory).
                content.sound = .defaultCritical
                content.interruptionLevel = .timeSensitive
                content.categoryIdentifier = Notes.clockCategory
                content.userInfo = ["clock": item.id]
                // The one the watch's own alarm rings comes a few seconds after, in case watchOS didn't start it;
                // the alarm takes it back as it starts.
                let wait = due.timeIntervalSinceNow + (item.id == covered ? 4 : 0)
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)
                center.add(UNNotificationRequest(identifier: "clock.\(item.id)", content: content, trigger: trigger))
            }
        }
    }

    func notifications(since: Int) async throws -> JSON {
        try await run { try await $0.command("notifications", arg: String(since)) }
    }

    /// The briefing's cards, newest first, as the page shows them.
    func briefing() async throws -> [JSON] {
        try await run { try await $0.command("briefing", arg: "open") }["cards"].array
    }

    func dismissCard(_ id: String) async throws {
        try await run { try await $0.command("briefing-dismiss", arg: id) }
    }

    // Music ----------------------------------------------------------

    /// What Flash plays itself, or a music app on the computer plays.
    func refreshPlaying() async {
        guard let answer = try? await run({ try await $0.command("music-now") }) else { return }
        take(playing: answer)
    }

    /// Shows the player again, every song in it.
    func showPlayer() async throws {
        take(playing: try await run { try await $0.command("player-shows", arg: "all") })
    }

    private func take(playing answer: JSON) {
        let now = NowPlaying(answer["now"])
        if now != playing { playing = now }
        let shows = answer["shows"].string.isEmpty ? "all" : answer["shows"].string
        if shows != playerShows { playerShows = shows }
        ownMusic = answer["own_state"].string
    }

    /// pause, resume, previous, next, seek or volume (VALUE, 0 to 100).
    func musicDo(_ action: String, value: Double? = nil) async throws {
        var extra: [String: Any] = [:]
        if let value { extra["value"] = value }
        take(playing: try await run { try await $0.command("music-player", arg: action, extra) })
    }

    // Voice ----------------------------------------------------------

    /// What PCM (16 kHz mono 16-bit) says, heard by the listening model on
    /// the computer: the one Flash's own page and voice mode use.
    func hear(_ pcm: Data) async throws -> String {
        let heard = try await run {
            try await $0.slow.post("/api/voice/hear", ["data": pcm.base64EncodedString()])
        }
        return heard["text"].string
    }

    /// TEXT in Flash's own voice, as a WAV, when the computer has one:
    /// in SPARK's own voice when a spark says it.
    func voice(_ text: String, spark: String = "") async throws -> Data {
        var body: [String: Any] = ["text": text]
        if !spark.isEmpty { body["spark"] = spark }
        let said = try await run { try await $0.post("/api/voice/say", body) }
        guard let audio = Data(base64Encoded: said["audio"].string), !audio.isEmpty else {
            throw LinkError.refused("No voice on the computer.")
        }
        return audio
    }
}
