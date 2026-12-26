import SwiftUI
import WatchKit
import WidgetKit

/// Where Flash is reached, and how replies are read.
struct SettingsView: View {
    @EnvironmentObject private var flash: Flash
    @AppStorage(Prefs.readAloud) private var readAloud = false
    @AppStorage(Prefs.flashVoice) private var flashVoice = true
    @AppStorage("updateComputerAddresses") private var updateComputerAddresses = true
    @AppStorage(Prefs.shortReplies) private var shortReplies = true
    @AppStorage(Prefs.notifyReplies) private var notifyReplies = true
    @AppStorage(Prefs.notifyFlash) private var notifyFlash = true
    @AppStorage(Prefs.shareLocation) private var shareLocation = false
    @AppStorage(Prefs.flashEar) private var flashEar = true
    @AppStorage(Prefs.handsFree) private var handsFree = true
    @AppStorage(Prefs.newChatModel) private var newChatModel = ""
    @AppStorage(Prefs.leaveToPhone) private var leaveToPhone = true
    @AppStorage(Companion.pref) private var companionPick = ""
    @ObservedObject private var locator = Locator.shared
    @State private var confirming = false
    @State private var opening = false
    @State private var closingTunnel = false
    @State private var askingTunnelOff = false
    @State private var problem: String?
    @State private var checkingTunnel = false
    @State private var tunnelCheck: String?

    /// The model picked for new chats is one Flash no longer offers.
    private var newChatGone: Bool {
        guard !newChatModel.isEmpty, let offered = flash.modelChoices, !offered.all.isEmpty else { return false }
        return !offered.all.contains(newChatModel)
    }

    var body: some View {
        List {
            Section {
                ForEach(flash.pairing?.addresses ?? [], id: \.self) { address in
                    HStack(spacing: 8) {
                        Image(systemName: FlashClient.isLocal(address) ? "wifi" : "globe")
                            .foregroundStyle(.secondary)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(FlashClient.routeLabel(address, tunnel: flash.publicAddress))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(FlashClient.displayAddress(address))
                                .font(.footnote)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 0)
                        if address == flash.pairing?.address {
                            Image(systemName: "checkmark")
                                .font(.caption)
                                .foregroundStyle(Color.accentColor)
                                .accessibilityLabel("In use")
                        }
                    }
                }

                if flash.publicAddress == nil {
                    Button {
                        Task { await openPublicLink() }
                    } label: {
                        if opening {
                            HStack {
                                ProgressView().frame(width: 18)
                                Text("Opening a public link...")
                                    .font(.footnote)
                            }
                        } else {
                            Label("Reach from anywhere", systemImage: "globe")
                        }
                    }
                    .disabled(opening)
                } else {
                    Button {
                        Task { await checkTunnel() }
                    } label: {
                        if checkingTunnel {
                            HStack {
                                ProgressView().frame(width: 18)
                                Text("Testing tunnel…").font(.footnote)
                            }
                        } else {
                            Label("Test tunnel", systemImage: "checkmark.shield")
                        }
                    }
                    .disabled(checkingTunnel || closingTunnel)
                    if let tunnelCheck { Note(Text(tunnelCheck)) }
                    Button(role: .destructive) {
                        askingTunnelOff = true
                    } label: {
                        if closingTunnel {
                            HStack {
                                ProgressView().frame(width: 18)
                                Text("Turning off...").font(.footnote)
                            }
                        } else {
                            Label("Turn off the tunnel", systemImage: "xmark.icloud")
                        }
                    }
                    .disabled(closingTunnel)
                    .confirmationDialog("Turn off the tunnel?", isPresented: $askingTunnelOff) {
                        Button("Turn off", role: .destructive) { Task { await closeTunnel() } }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Flash's public link stops working. Away from your Wi-Fi, the watch can't reach Flash until it's on again.")
                    }
                }
                if let problem {
                    Text(problem)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                Note(Text(flash.publicAddress == nil
                     ? "Private Tailscale addresses require a Tailscale client. Use a public HTTPS tunnel for cellular access; this makes Flash reachable from the internet."
                     : "The Flash tunnel is configured. Test on cellular to confirm it reaches your computer."))
            } header: {
                Text("Flash")
            }

            Section {
                ForEach(flash.servers) { server in
                    Button {
                        flash.use(server.id)
                        Task { await flash.refresh() }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "desktopcomputer")
                                .foregroundStyle(.secondary)
                                .frame(width: 18)
                            Text(Flash.label(server))
                                .font(.footnote)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if let badge = FlashClient.tailnetBadgeLabel(server) {
                                // The same small green connected-points mark
                                // as on the iPhone. This is a saved route,
                                // not a claim of live cellular reachability.
                                Image(systemName: "point.3.filled.connected.trianglepath.dotted")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.green)
                                    .frame(width: 24, height: 24)
                                    .background(Circle().fill(Color.green.opacity(0.14)))
                                    .accessibilityLabel(badge)
                            }
                            Spacer(minLength: 0)
                            if server.id == flash.pairing?.id {
                                Image(systemName: "checkmark")
                                    .font(.caption)
                                    .foregroundStyle(Color.accentColor)
                                    .accessibilityLabel("In use")
                            }
                        }
                    }
                }
                NavigationLink {
                    PairView(adding: true)
                } label: {
                    Label("Pair another computer", systemImage: "plus")
                }
                Note(Text("The watch talks to the one with a check. Tap another to switch."))
                if flash.servers.contains(where: { FlashClient.tailnetBadgeLabel($0) != nil }) {
                    Note(Text("The green Tailscale mark means an address is saved. A private route needs Tailscale; a public Funnel must be tested on cellular."))
                }
            } header: {
                Text("Computers")
            }

            Section {
                Picker("Spark", selection: $companionPick) {
                    Text("First by name").tag("")
                    ForEach(flash.sparks.sorted { $0.name < $1.name }) { spark in
                        Text(spark.name).tag(spark.id)
                    }
                    Text("None").tag(Companion.none)
                }
                Note(Text("On top of the first screen, with Message and Call. On the watch face, add Flash's spark, Message and Call shortcuts."))
            } header: {
                Text("On your wrist")
            }

            Section {
                Toggle("Replies", isOn: $notifyReplies)
                Toggle("Questions and Flash's notifications", isOn: $notifyFlash)
                Note(Text("While Flash is open on the watch, at once. Closed, watchOS checks a few times an hour."))
            } header: {
                Text("Notify me")
            }

            HeadphonesSection()

            Section {
                Toggle("Update computer addresses", isOn: $updateComputerAddresses)
            } footer: {
                Text("Turn off to keep your saved addresses instead of accepting new local IP addresses from Flash.")
            }

            Section {
                if flash.phoneRings {
                    Toggle("Leave it to my iPhone", isOn: $leaveToPhone)
                        .onChange(of: leaveToPhone) { Task { await flash.refreshClock() } }
                }
            } header: {
                Text("Timers and alarms")
            } footer: {
                Text(flash.phoneRings && leaveToPhone
                     ? "Your iPhone rings Flash's timers as its own alarms, and their alert comes to this watch."
                     : "Flash's timers ring as the watch's own alarm, even with the app closed. Set them by asking Flash.")
            }

            Section {
                Toggle("Talk with Flash's ear", isOn: $flashEar)
                if flashEar {
                    Toggle("Hands-free calls", isOn: $handsFree)
                }
                Note(Text(flashEar
                     ? "Talk sends what you say to Flash on your computer, which hears it with its own listening model and stops when you do. Double tap your fingers to start. On a call, hands free opens the mic when it's your turn."
                     : "Off, Reply uses the watch's own dictation."))
            } header: {
                Text("Talking")
            }

            Section {
                NavigationLink {
                    ModelPickerView(title: "New chats", selected: newChatModel) { newChatModel = $0 }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Model")
                        ModelName(model: newChatModel, choices: flash.modelChoices ?? ModelChoices())
                            .foregroundStyle(.secondary)
                    }
                }
                .task { _ = try? await flash.models() }
                Note(Text(newChatGone
                     ? "Flash doesn't offer this model now, so new chats use Flash's default until it does."
                     : "The model new chats from the watch start on, from what Flash offers. New chat can change it for one chat."))
            } header: {
                Text("New chats")
            }

            Section("Replies") {
                Toggle("Read new replies aloud", isOn: $readAloud)
                Toggle("Flash's own voice", isOn: $flashVoice)
                Toggle("Short replies", isOn: $shortReplies)
            }

            Section {
                Toggle("Let Flash see my location", isOn: $shareLocation)
                if shareLocation, let trouble = locator.problem {
                    Text(trouble)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                Note(Text("On, the watch tells Flash where it is when you use it, so Flash can answer \"near me\". Off, it finds nothing and sends nothing, and Flash forgets the last place."))
            } header: {
                Text("Location")
            }

            Section {
                Button("Unpair this computer", role: .destructive) {
                    confirming = true
                }
                Note(Text("Unpairs only the computer in use. To rename this watch or sign it out from the computer, use Watch in Flash's sidebar."))
            }
        }
        .navigationTitle("Settings")
        .task { await flash.syncAddresses(force: true) }
        .onChange(of: companionPick) { Companion.keep(flash) }
        .onChange(of: shareLocation) {
            if shareLocation {
                Locator.shared.update(flash, force: true)
            } else {
                Locator.shared.stop(flash)
            }
        }
        .confirmationDialog("Unpair from \(flash.pairing.map(Flash.label) ?? "this computer")?", isPresented: $confirming) {
            Button("Unpair", role: .destructive) { flash.unpair() }
        } message: {
            Text("You'll need a new code from that computer to pair again.")
        }
    }

    private func checkTunnel() async {
        checkingTunnel = true
        problem = nil
        tunnelCheck = nil
        defer { checkingTunnel = false }
        do {
            let endpoint = try await flash.checkPublicLink()
            tunnelCheck = "Connected to \(endpoint) from this Watch. Turn Wi-Fi off and test again to check cellular."
            WKInterfaceDevice.current().play(.success)
        } catch {
            problem = error.localizedDescription
            WKInterfaceDevice.current().play(.failure)
        }
    }

    private func closeTunnel() async {
        tunnelCheck = nil
        closingTunnel = true
        defer { closingTunnel = false }
        do {
            try await flash.closePublicLink()
            problem = nil
            WKInterfaceDevice.current().play(.success)
        } catch {
            problem = error.localizedDescription
            WKInterfaceDevice.current().play(.failure)
        }
    }

    private func openPublicLink() async {
        opening = true
        problem = nil
        tunnelCheck = nil
        defer { opening = false }
        do {
            try await flash.openPublicLink()
            WKInterfaceDevice.current().play(.success)
        } catch {
            problem = error.localizedDescription
            WKInterfaceDevice.current().play(.failure)
        }
    }
}

/// A line of explanation under a section's rows: a plain row, not a section
/// footer (long footers in a watch's list made it stall at the bottom).
private struct Note: View {
    let text: Text
    init(_ text: Text) { self.text = text }

    var body: some View {
        text
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .listRowBackground(Color.clear)
    }
}
