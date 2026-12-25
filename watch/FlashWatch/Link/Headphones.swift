import AVFoundation
import Foundation
import SwiftUI
import WatchKit

// The headphones connected to this watch, as Flash sees them: what watchOS
// says sound plays through, and, for headphones a profile from Flash
// reaches over Bluetooth LE (HeadphoneLinks), their own controls. Reported
// to Flash ("device-headphones") whenever it changes. The watch holds no
// event stream, so while the app is open it asks Flash every few seconds
// whether anything waits for it ("device-headphones-asks").

@MainActor
final class Headphones: ObservableObject {
    static let shared = Headphones()
    static let bluetoothKey = "headphones.bluetooth"
    static let headsetMicKey = "headphones.headsetMic"
    static let profilesKey = "headphones.profiles"
    static let versionKey = "headphones.profilesVersion"

    struct Choice: Equatable, Identifiable {
        var value: Int
        var label: String
        var id: Int { value }
    }

    struct Control: Equatable, Identifiable {
        var id: String
        var label: String
        var kind: String
        var value: Int?
        var choices: [Choice] = []
        var min = 0
        var max = 0
        var readOnly = false
        var unit = ""

        var json: [String: Any] {
            var out: [String: Any] = ["id": id, "label": label, "kind": kind]
            if let value { out["value"] = kind == "toggle" ? (value != 0) as Any : value as Any }
            if kind == "choice" { out["choices"] = choices.map { ["value": $0.value, "label": $0.label] } }
            if kind == "level" {
                out["min"] = min
                out["max"] = max
                if !unit.isEmpty { out["unit"] = unit }
            }
            if readOnly { out["read_only"] = true }
            return out
        }
    }

    struct Pair: Equatable, Identifiable {
        var id: String
        var name: String
        var kind: String
        var battery: Int?
        var controls: [Control]
        var notes = ""
        var link: UUID?
        // Only routes watchOS is currently using can show its local volume.
        var audioOutput = false

        var json: [String: Any] {
            var out: [String: Any] = ["id": id, "name": name, "kind": kind,
                                      "controls": controls.map(\.json)]
            if let battery { out["battery"] = battery }
            if !notes.isEmpty { out["notes"] = notes }
            return out
        }
    }

    @Published private(set) var pairs: [Pair] = []
    @Published private(set) var problem: String?

    private let links = HeadphoneLinks.shared
    private weak var flash: Flash?
    private var started = false
    private var reporting: Task<Void, Never>?
    private var lastReport: [[String: Any]] = []
    private var volumeObserver: NSKeyValueObservation?

    static var headsetMicOn: Bool { UserDefaults.standard.bool(forKey: headsetMicKey) }

    var bluetoothOn: Bool { UserDefaults.standard.object(forKey: Self.bluetoothKey) as? Bool ?? true }

    func start(_ flash: Flash) {
        self.flash = flash
        guard !started else { return }
        started = true
        links.profiles = Self.keptProfiles()
        links.changed = { [weak self] in self?.redraw() }
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.routeChanged() }
        }
        volumeObserver = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.redraw() }
        }
        routeChanged()
    }

    /// While the app is open: what's connected, said to Flash, and its asks
    /// taken, until the task ends.
    func watch(_ flash: Flash) async {
        start(flash)
        redraw()
        await report(force: true)
        var round = 0
        while !Task.isCancelled {
            // Quick while there are headphones to change, slow otherwise.
            try? await Task.sleep(nanoseconds: pairs.isEmpty ? 20_000_000_000 : 4_000_000_000)
            guard !Task.isCancelled, flash.pairing != nil else { continue }
            round += 1
            // Some watchOS versions update audio routes/volume only on a subsequent read.
            redraw()
            if let asked = try? await flash.run({ try await $0.command("device-headphones-asks") }) {
                for ask in asked["asks"].array { await take(ask) }
            }
            if round % 15 == 0 { await report(force: true) }
        }
    }

    func setBluetooth(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.bluetoothKey)
        if on { links.start() }
        redraw()
    }

    private func routeChanged() {
        if bluetoothOn, !links.profiles.isEmpty, hasHeadphones { links.start() }
        redraw()
    }

    private var hasHeadphones: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { Self.kind($0.portType) != nil }
    }

    static func kind(_ port: AVAudioSession.Port) -> String? {
        switch port {
        case .bluetoothA2DP, .bluetoothHFP: return "bluetooth"
        case .bluetoothLE: return "bluetooth le"
        case .headphones: return "wired"
        default: return nil
        }
    }

    private func redraw() {
        var made: [Pair] = []
        let session = AVAudioSession.sharedInstance()
        let route = session.currentRoute
        for port in route.outputs {
            guard let transport = Self.kind(port.portType),
                  let kind = HeadphoneRoute.kind(name: port.portName, transport: transport) else { continue }
            var controls: [Control] = []
            if let volume = HeadphoneRoute.volumePercent(session.outputVolume) {
                controls.append(Control(id: "watch-output-volume", label: "Watch output volume",
                                        kind: "level", value: volume, min: 0, max: 100,
                                        readOnly: true, unit: "%"))
            }
            let notes = kind == "AirPods"
                ? "Use Watch volume below. Listening modes are in Control Center on supported AirPods; battery isn't exposed to Flash."
                : ""
            made.append(Pair(id: "route:" + port.uid, name: port.portName, kind: kind,
                             controls: controls, notes: notes, audioOutput: true))
        }
        // Recording may have no output route while a Bluetooth mic is active.
        // Say which input is actually in use, rather than claiming earbuds vanished.
        for port in route.inputs where port.portType == .bluetoothHFP {
            if let index = made.firstIndex(where: {
                $0.id == "route:" + port.uid || $0.name == port.portName
            }) {
                made[index].notes += (made[index].notes.isEmpty ? "" : " ") + "Headset microphone selected."
            } else {
                made.append(Pair(id: "route:" + port.uid, name: port.portName,
                                 kind: HeadphoneRoute.kind(name: port.portName, transport: "bluetooth") ?? "bluetooth",
                                 controls: [], notes: "Headset microphone selected."))
            }
        }
        for found in bluetoothOn ? links.found : [] {
            let own = linkControls(found)
            if let index = made.firstIndex(where: { Self.same($0.name, found.name) }) {
                made[index].controls += own.controls
                made[index].battery = own.battery
                made[index].link = found.id
                if let problem = found.problem {
                    made[index].notes += (made[index].notes.isEmpty ? "" : " ") + problem
                }
            } else {
                var pair = Pair(id: "le:" + found.id.uuidString, name: found.name, kind: "bluetooth le",
                                battery: own.battery, controls: own.controls, notes: found.problem ?? "")
                pair.link = found.id
                made.append(pair)
            }
        }
        let changed = made != pairs
        if changed { pairs = made }
        switch links.state {
        case .unauthorized where bluetoothOn && hasHeadphones:
            problem = "Bluetooth isn't allowed for Flash on this watch, so it can't reach your headphones' own controls."
        case .poweredOff where bluetoothOn && hasHeadphones:
            problem = "Bluetooth is off."
        default:
            problem = nil
        }
        if changed { reportSoon() }
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        let x = a.lowercased(), y = b.lowercased()
        return !x.isEmpty && !y.isEmpty && (x == y || x.contains(y) || y.contains(x))
    }

    private func linkControls(_ found: HeadphoneLinks.Found) -> (controls: [Control], battery: Int?) {
        guard let profile = links.profiles.first(where: { $0.id == found.profile }) else { return ([], nil) }
        var controls: [Control] = []
        var battery: Int?
        for c in profile.controls {
            let value = found.values[c.id]
            if c.battery {
                battery = value
                continue
            }
            guard found.ready, value != nil else { continue }
            var choices = c.choices.map { Choice(value: $0.value, label: $0.label) }
            for extra in found.named[c.id] ?? [] where !choices.contains(where: { $0.value == extra.value }) {
                choices.append(.init(value: extra.value, label: extra.label))
            }
            controls.append(Control(id: c.id, label: c.label, kind: c.kind, value: value, choices: choices,
                                    min: c.min, max: c.max, readOnly: c.write == nil))
        }
        return (controls, battery)
    }

    // Telling Flash ---------------------------------------------------------

    private func reportSoon() {
        reporting?.cancel()
        reporting = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            await self?.report()
        }
    }

    private var body: [String: Any] {
        var out: [String: Any] = ["kind": "watch", "headphones": pairs.map(\.json)]
        if let problem { out["can"] = problem }
        return out
    }

    func report(force: Bool = false) async {
        guard let flash, flash.pairing != nil else { return }
        let now = pairs.map(\.json)
        guard force || !NSArray(array: now).isEqual(to: lastReport) else { return }
        let sent = body
        guard let said = try? await flash.run({ try await $0.command("device-headphones", sent) }) else { return }
        lastReport = now
        if said["profiles_version"].string != UserDefaults.standard.string(forKey: Self.versionKey) {
            await fetchProfiles()
        }
    }

    func fetchProfiles() async {
        guard let flash, let found = try? await flash.run({ try await $0.command("headphone-profiles") }) else { return }
        let list = found["profiles"].array
        if let data = try? JSONSerialization.data(withJSONObject: list.map(Self.plain)) {
            UserDefaults.standard.set(data, forKey: Self.profilesKey)
        }
        UserDefaults.standard.set(found["version"].string, forKey: Self.versionKey)
        links.profiles = list.compactMap(HeadphoneProfile.init)
        routeChanged()
    }

    private static func keptProfiles() -> [HeadphoneProfile] {
        guard let data = UserDefaults.standard.data(forKey: profilesKey) else { return [] }
        return JSON.parse(data).array.compactMap(HeadphoneProfile.init)
    }

    private static func plain(_ json: JSON) -> Any {
        switch json {
        case .null: return NSNull()
        case .flag(let b): return b
        case .num(let n): return n
        case .text(let t): return t
        case .list(let items): return items.map(plain)
        case .dict(let fields): return fields.mapValues(plain)
        }
    }

    // Flash's asks ----------------------------------------------------------

    func take(_ ask: JSON) async {
        var ok = true
        var said = ""
        do {
            if ask["control"].string.isEmpty {
                if bluetoothOn {
                    links.look()
                    for found in links.found { await links.readAll(found.id) }
                }
                said = pairs.isEmpty ? "No headphones are connected to this watch." : "Looked again."
            } else {
                said = try await change(pair: ask["headphones"].string, control: ask["control"].string,
                                        value: ask["value"])
            }
        } catch {
            ok = false
            said = error.localizedDescription
        }
        redraw()
        var answer = body
        answer["id"] = ask["id"].string
        answer["ok"] = ok
        answer["said"] = said
        let sent = answer
        _ = try? await flash?.run({ try await $0.command("device-headphones-done", sent) })
        lastReport = pairs.map(\.json)
    }

    enum Refusal: LocalizedError {
        case why(String)
        var errorDescription: String? {
            switch self {
            case .why(let said): return said
            }
        }
    }

    @discardableResult
    func change(pair id: String, control: String, value: JSON) async throws -> String {
        guard let pair = pairs.first(where: { $0.id == id }) ?? (pairs.count == 1 ? pairs.first : nil) else {
            throw Refusal.why("Those headphones aren't connected to this watch now.")
        }
        guard let wanted = pair.controls.first(where: { $0.id == control }) else {
            throw Refusal.why("\(pair.name) has no \(control) control here.")
        }
        guard !wanted.readOnly else {
            throw Refusal.why("\(wanted.label) can only be changed using the system controls on your Watch.")
        }
        guard bluetoothOn, let link = pair.link else {
            throw Refusal.why("\(pair.name) has no \(control) control here.")
        }
        let number: Int
        if case .flag(let on) = value { number = on ? 1 : 0 } else { number = value.int }
        try await links.set(link, control: control, value: number)
        let label = wanted.choices.first { $0.value == number }?.label
        return "\(wanted.label) on \(pair.name): \(label ?? (wanted.kind == "toggle" ? (number != 0 ? "on" : "off") : "\(number)"))."
    }
}

/// The headphones on this watch, in Settings.
struct HeadphonesSection: View {
    @EnvironmentObject private var flash: Flash
    @ObservedObject private var headphones = Headphones.shared
    @State private var bluetooth = Headphones.shared.bluetoothOn
    @AppStorage(Headphones.headsetMicKey) private var headsetMic = false
    @State private var problem: String?

    var body: some View {
        Section {
            if headphones.pairs.isEmpty {
                Text("None connected").foregroundStyle(.secondary)
            }
            ForEach(headphones.pairs) { pair in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        if pair.kind == "AirPods" {
                            Image(systemName: "airpods")
                        }
                        Text(pair.name).lineLimit(1)
                        if let battery = pair.battery {
                            Text("\(battery)%").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    if !pair.notes.isEmpty {
                        Text(pair.notes).font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(pair.controls.filter { $0.kind == "choice" && !$0.readOnly }) { control in
                        Picker(control.label, selection: Binding(
                            get: { control.value ?? -1 },
                            set: { set(pair, control, .num(Double($0))) })) {
                            ForEach(control.choices) { Text($0.label).tag($0.value) }
                        }
                    }
                    ForEach(pair.controls.filter { $0.kind == "toggle" && !$0.readOnly }) { control in
                        Toggle(control.label, isOn: Binding(
                            get: { (control.value ?? 0) != 0 },
                            set: { set(pair, control, .flag($0)) }))
                    }
                }
                .padding(.vertical, 4)
            }
            if headphones.pairs.contains(where: { $0.audioOutput }) {
                NavigationLink {
                    List {
                        Section {
                            WatchOutputVolume()
                            Text("Tap the control and turn the Digital Crown. Changes are made by watchOS.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }.navigationTitle("Watch volume")
                } label: {
                    HStack {
                        Text("Watch volume")
                        Spacer()
                        if let value = headphones.pairs.compactMap({
                            $0.controls.first(where: { $0.id == "watch-output-volume" })?.value
                        }).first {
                            Text("\(value)%").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if #available(watchOS 11.0, *) {
                Toggle("Prefer headset mic", isOn: $headsetMic)
                Text("Use the connected Bluetooth headset's microphone for Talk and calls when watchOS permits it.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Toggle("Reach their own controls", isOn: $bluetooth)
                .onChange(of: bluetooth) { headphones.setBluetooth(bluetooth) }
            if let problem = problem ?? headphones.problem {
                Text(problem).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Headphones")
        } footer: {
            Text("Pair AirPods in Watch Settings, Bluetooth. Flash reports supported controls while the app is open; watchOS manages AirPods listening modes and system volume.")
        }
        .task { headphones.start(flash) }
    }

    private func set(_ pair: Headphones.Pair, _ control: Headphones.Control, _ value: JSON) {
        problem = nil
        Task {
            do {
                try await headphones.change(pair: pair.id, control: control.id, value: value)
                await headphones.report(force: true)
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

/// Visible, system-owned volume control. Nothing sets system volume behind
/// the user's back or steals focus from the rest of Flash's Settings.
private struct WatchOutputVolume: WKInterfaceObjectRepresentable {
    typealias WKInterfaceObjectType = WKInterfaceVolumeControl

    func makeWKInterfaceObject(context: Context) -> WKInterfaceVolumeControl {
        WKInterfaceVolumeControl(origin: .local)
    }

    func updateWKInterfaceObject(_ control: WKInterfaceVolumeControl, context: Context) {}
}
