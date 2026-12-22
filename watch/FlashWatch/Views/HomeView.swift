import SwiftUI

/// The first screen: the spark on your wrist, a new chat, the sparks and
/// their teams, the latest chats, and the projects they are in.
struct HomeView: View {
    @EnvironmentObject private var flash: Flash
    @EnvironmentObject private var calls: Calls
    @Environment(\.scenePhase) private var phase
    @State private var path = NavigationPath()
    @State private var problem: String?
    @State private var newChat: NewChatAsk?
    @State private var messaging: Spark?
    /// A watch face shortcut tapped before the sparks were known.
    @State private var waitingLink: URL?
    @ObservedObject private var notes = NoteDelegate.shared
    @ObservedObject private var launch = Launch.shared
    @AppStorage(Companion.pref) private var companionPick = ""
    @AppStorage(Prefs.flashEar) private var flashEar = true
    /// Talking to Flash, for a new chat.
    @State private var talking = false

    /// The chat on screen, whose replies need no notification.
    private var openChat: String { flash.onScreen }

    /// How many chats the first screen shows before "All chats".
    private let recent = 6

    var body: some View {
        lists
        // A tapped notification opens its chat.
        .onChange(of: notes.opened) {
            if let chat = notes.opened {
                notes.opened = nil
                path.append(Route.chat(chat))
            }
        }
        .onAppear {
            #if DEBUG
            // The screenshots' made-up Flash asks for nothing.
            if UserDefaults.standard.bool(forKey: "FlashDemo") { return }
            #endif
            Notes.ask()
        }
        // The widgets, tapped: the clock, or the spark on the wrist.
        .onOpenURL { url in
            if url.host == "clock" {
                path.append(Route.clock)
            }
            if url.host == "companion" { follow(url) }
            if url.host == "talk" { talk() }
        }
        // Asked out loud, by a shortcut or by the Action button to talk.
        .onChange(of: launch.talk) {
            if launch.talk {
                launch.talk = false
                talk()
            }
        }
        .onAppear {
            if launch.talk {
                launch.talk = false
                talk()
            }
        }
        .sheet(isPresented: $talking) {
            TalkSheet { id in
                path.append(Route.chat(id))
            }
            .environmentObject(flash)
        }
        .onChange(of: flash.loaded) {
            if let link = waitingLink, flash.loaded {
                waitingLink = nil
                follow(link)
            }
        }
        .sheet(item: $newChat) { ask in
            NavigationStack {
                NewChatSheet(project: ask.project) { id in
                    path.append(Route.chat(id))
                }
            }
        }
        .sheet(item: $messaging) { spark in
            CompanionMessageSheet(spark: spark) {
                path.append(Route.team(Companion.team(spark)))
            }
        }
        #if DEBUG
        .onAppear {
            if UserDefaults.standard.bool(forKey: "FlashNewChat") { newChat = NewChatAsk(project: "") }
        }
        #endif
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                await flash.refresh()
                await Notes.check(flash, quiet: openChat)
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private var lists: some View {
        NavigationStack(path: $path) {
            List {
                if let problem = problem ?? flash.problem {
                    Section {
                        Label(problem, systemImage: "wifi.exclamationmark")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                if let spark = companion {
                    Section {
                        CompanionCard(spark: spark)
                    }
                }

                Section {
                    if flashEar {
                        Button {
                            talk()
                        } label: {
                            Label("Talk to Flash", systemImage: "waveform")
                        }
                        .listItemTint(.accentColor)
                    }
                    Button {
                        newChat = NewChatAsk(project: "")
                    } label: {
                        Label("New chat", systemImage: "square.and.pencil")
                    }
                    .listItemTint(.accentColor)
                }

                Section {
                    if let now = flash.playing {
                        NavigationLink(value: Route.player) {
                            PlayingRow(now: now)
                        }
                    }
                    NavigationLink(value: Route.briefing) {
                        Row(title: "Briefing", icon: "newspaper")
                    }
                    NavigationLink(value: Route.clock) {
                        ClockHomeRow(lead: flash.clock.lead)
                    }
                    NavigationLink(value: Route.sparks) {
                        Row(title: "Sparks", icon: "sparkles",
                            count: flash.sparks.filter(\.needsYou).count,
                            warn: true)
                    }
                    if !flash.teams.isEmpty {
                        NavigationLink(value: Route.teams) {
                            Row(title: "Team chats", icon: "person.3",
                                count: flash.teams.reduce(0) { $0 + $1.unread })
                        }
                    }
                }

                Section("Chats") {
                    if flash.chats.isEmpty {
                        Text(flash.loaded ? "No chats yet." : "Loading...")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(flash.chats.prefix(recent)) { chat in
                        NavigationLink(value: Route.chat(chat.id)) {
                            ChatRow(chat: chat)
                        }
                    }
                    if flash.chats.count > recent {
                        NavigationLink(value: Route.chats) {
                            Text("All chats")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                let groups = ProjectGroup.of(flash)
                if !groups.isEmpty {
                    Section("Projects") {
                        ForEach(groups) { group in
                            NavigationLink(value: Route.project(group.id)) {
                                ProjectRow(group: group)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Flash")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: Route.settings) {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .chat(let id): ChatView(id: id)
                case .chats: ChatsView()
                case .project(let id): ProjectView(id: id) { newChat = NewChatAsk(project: id) }
                case .sparks: SparksView()
                case .spark(let id): SparkView(id: id)
                case .teams: TeamsView()
                case .team(let id): TeamChatView(id: id)
                case .briefing: BriefingView()
                case .clock: ClockView()
                case .settings: SettingsView()
                case .player: PlayerView()
                }
            }
        }
    }

    /// The spark on the wrist, unless Settings has none.
    private var companion: Spark? {
        _ = companionPick
        return Companion.spark(in: flash)
    }

    /// Talking to Flash, over whatever is open: a sheet, or nothing.
    private func talk() {
        guard flash.pairing != nil else { return }
        newChat = nil
        messaging = nil
        talking = true
    }

    /// A watch face shortcut: the spark's messages, a message to it, or a
    /// call.
    private func follow(_ url: URL) {
        guard let spark = companion else {
            // Not heard from Flash yet: once the sparks are in.
            if !flash.loaded {
                waitingLink = url
            } else if url.path == "/message" {
                // No spark on the wrist: a message is a new chat.
                newChat = NewChatAsk(project: "")
            }
            return
        }
        switch url.path {
        case "/message":
            messaging = spark
        case "/call":
            Task { await calls.place(spark) }
        default:
            // The spark itself on the watch face, or /messages: what it
            // says to you, and you to it.
            path = NavigationPath()
            path.append(Route.team(Companion.team(spark)))
        }
    }
}

/// What New chat was opened for: a project, or none.
struct NewChatAsk: Identifiable {
    let project: String
    var id: String { project }
}

/// A project and its chats, newest first.
struct ProjectGroup: Identifiable {
    let id: String
    let name: String
    let chats: [ChatItem]

    var working: Int { chats.filter(\.busy).count }

    /// The projects with chats in them, the one worked in last first. A
    /// chat in a project the watch doesn't know yet waits for it.
    @MainActor
    static func of(_ flash: Flash) -> [ProjectGroup] {
        let byProject = Dictionary(grouping: flash.chats.filter { !$0.project.isEmpty }, by: \.project)
        return flash.projects.compactMap { project -> ProjectGroup? in
            guard let chats = byProject[project.id], !chats.isEmpty else { return nil }
            return ProjectGroup(id: project.id, name: project.shownName, chats: chats)
        }
        .sorted { ($0.chats.map(\.updated).max() ?? 0) > ($1.chats.map(\.updated).max() ?? 0) }
    }
}

/// A project in a list: its name, and how many chats, or that one works.
struct ProjectRow: View {
    let group: ProjectGroup

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder.fill")
                .foregroundStyle(Color.accentColor)
                .frame(width: 22)
            Text(group.name)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            if group.working > 0 {
                Dots(color: .accentColor, size: 4)
            } else {
                Text("\(group.chats.count)")
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// One project: a new chat in it, and its chats.
struct ProjectView: View {
    let id: String
    let newChat: () -> Void
    @EnvironmentObject private var flash: Flash

    var body: some View {
        let chats = flash.chats.filter { $0.project == id }
        List {
            Section {
                Button(action: newChat) {
                    Label("New chat here", systemImage: "square.and.pencil")
                }
                .listItemTint(.accentColor)
            }
            Section {
                if chats.isEmpty {
                    Text("No chats in it yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(chats) { chat in
                    NavigationLink(value: Route.chat(chat.id)) {
                        ChatRow(chat: chat, showProject: false)
                    }
                }
            }
        }
        .navigationTitle(flash.project(id)?.shownName ?? "Project")
    }
}

/// A row with an icon, a title, and a count when there is one.
struct Row: View {
    let title: String
    let icon: String
    var count = 0
    var warn = false

    var body: some View {
        HStack(spacing: 8) {
            if !icon.isEmpty {
                // Sized to fit a fixed box: a wide symbol such as three
                // people would otherwise run off the edge of the row.
                Image(systemName: icon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 24, height: 20)
                    .foregroundStyle(Color.accentColor)
            }
            Text(title)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer()
            if count > 0 {
                Text("\(count)")
                    .font(.footnote.weight(.semibold))
                    .monospacedDigit()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(warn ? Color.orange : Color.accentColor, in: Capsule())
                    .foregroundStyle(.black)
            }
        }
    }
}

/// A chat in a list: its title, and whether it is working or waiting.
struct ChatRow: View {
    @EnvironmentObject private var flash: Flash
    let chat: ChatItem
    /// Its project's name under it, where the list doesn't say it already.
    var showProject = true

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                if chat.pinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.accentColor)
                }
                if chat.incognito {
                    Image(systemName: "eye.slash")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Private")
                }
                Text(chat.shownTitle)
                    .lineLimit(2)
            }
            HStack(spacing: 4) {
                if chat.busy {
                    Dots(color: .accentColor, size: 4)
                    Text("Working")
                } else if let what = chat.waiting.first {
                    Image(systemName: "clock")
                    Text(what).lineLimit(1)
                } else if let spark = flash.spark(chat.spark) {
                    Circle().fill(spark.color).frame(width: 6, height: 6)
                    Text(spark.name).lineLimit(1)
                } else if showProject, let project = flash.project(chat.project) {
                    Image(systemName: "folder")
                    Text(project.shownName).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(ago(chat.updated))
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

/// Every chat, newest first, grouped by project: those in none last.
struct ChatsView: View {
    @EnvironmentObject private var flash: Flash

    var body: some View {
        let groups = ProjectGroup.of(flash)
        let grouped = Set(groups.flatMap { $0.chats.map(\.id) })
        let rest = flash.chats.filter { !grouped.contains($0.id) }
        List {
            ForEach(groups) { group in
                Section(group.name) {
                    ForEach(group.chats) { chat in
                        NavigationLink(value: Route.chat(chat.id)) {
                            ChatRow(chat: chat, showProject: false)
                        }
                    }
                }
            }
            if !rest.isEmpty {
                Section {
                    ForEach(rest) { chat in
                        NavigationLink(value: Route.chat(chat.id)) {
                            ChatRow(chat: chat, showProject: false)
                        }
                    }
                } header: {
                    if !groups.isEmpty { Text("No project") }
                }
            }
        }
        .navigationTitle("Chats")
    }
}

/// The clock's row on the first screen: what rings, or the next countdown.
struct ClockHomeRow: View {
    let lead: ClockEntry?

    var body: some View {
        HStack {
            Label("Clock", systemImage: lead?.isTimer == false ? "alarm" : "timer")
            Spacer()
            if let lead {
                if lead.ringing != nil {
                    Text("Ringing").foregroundStyle(.orange)
                } else if let span = lead.span {
                    Text(timerInterval: span, countsDown: true)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: 60, alignment: .trailing)
                } else {
                    Text(lead.isTimer ? ClockSnapshot.clockText(lead.remaining) : lead.time)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        .font(.body)
    }
}
