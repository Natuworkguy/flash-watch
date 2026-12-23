import CoreBluetooth
import Foundation

// The Bluetooth LE side of headphone control: finds the headphones already
// connected to this device that a profile (HeadphoneProfile) can reach,
// opens their control channel, reads every control the profile names and
// changes one when asked. Only headphones the system already has connected
// are touched, never ones nearby that merely advertise. The same file runs
// on the phone and the watch.

@MainActor
final class HeadphoneLinks: NSObject, ObservableObject {
    static let shared = HeadphoneLinks()

    struct Found: Identifiable, Equatable {
        let id: UUID
        var name: String
        var profile: String
        var values: [String: Int] = [:]
        /// Choices the headphones themselves named (more_choices).
        var named: [String: [HeadphoneProfile.Choice]] = [:]
        var ready = false
        var problem: String?
    }

    enum State: String { case off, waiting, on, unauthorized, unsupported, poweredOff }

    @Published private(set) var found: [Found] = []
    @Published private(set) var state: State = .off

    /// Told whenever what is found or read changes.
    var changed: (() -> Void)?

    var profiles: [HeadphoneProfile] = [] {
        didSet { if profiles != oldValue, central != nil { look() } }
    }

    private var central: CBCentralManager?
    private var links: [UUID: Link] = [:]

    private final class Link {
        let peripheral: CBPeripheral
        let profile: HeadphoneProfile
        var candidates: [CBCharacteristic] = []
        var channel: CBCharacteristic?
        var pieces = HeadphonePieces()
        var busy = false
        var lastSent = Date.distantPast
        var waitingWrite: CheckedContinuation<Void, Error>?
        var waitingReply: (asked: Data, ok: [Int], go: CheckedContinuation<Data, Error>, serial: Int)?
        var serial = 0
        var waitingConnect: CheckedContinuation<Void, Error>?
        var waitingNotify: CheckedContinuation<Void, Error>?
        var waitingServices: CheckedContinuation<Void, Error>?
        var waitingCharacteristics: CheckedContinuation<Void, Error>?

        init(_ peripheral: CBPeripheral, _ profile: HeadphoneProfile) {
            self.peripheral = peripheral
            self.profile = profile
        }
    }

    enum LinkError: LocalizedError {
        case gone, noChannel, timedOut, refused, busy, unknown(String)
        var errorDescription: String? {
            switch self {
            case .gone: return "The headphones aren't connected any more."
            case .noChannel: return "The headphones didn't open their control channel."
            case .timedOut: return "The headphones didn't answer."
            case .refused: return "The headphones said no to that."
            case .busy: return "The headphones are still busy with the last change."
            case .unknown(let why): return why
            }
        }
    }

    /// Starts Bluetooth. The first time, the system asks the user.
    func start() {
        guard central == nil else {
            look()
            return
        }
        state = .waiting
        central = CBCentralManager(delegate: self, queue: .main,
                                   options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    /// Whether the system already said yes to Bluetooth, so starting it
    /// shows no question.
    static var allowed: Bool { CBManager.authorization == .allowedAlways }
    static var askedBefore: Bool { CBManager.authorization != .notDetermined }

    /// Looks again for connected headphones a profile reaches.
    func look() {
        guard let central, central.state == .poweredOn, !profiles.isEmpty else { return }
        let services = Array(Set(profiles.flatMap(\.services))).map(CBUUID.init(string:))
        let connected = central.retrieveConnectedPeripherals(withServices: services)
        let ids = Set(connected.map(\.identifier))
        for gone in links.keys where !ids.contains(gone) {
            links[gone] = nil
        }
        found.removeAll { !ids.contains($0.id) }
        for peripheral in connected where links[peripheral.identifier] == nil {
            open(peripheral)
        }
        changed?()
    }

    private func open(_ peripheral: CBPeripheral) {
        // The profile is settled once its service is found on it; the first
        // whose matching services it may have is tried first.
        guard let profile = profiles.first else { return }
        let link = Link(peripheral, profile)
        links[peripheral.identifier] = link
        peripheral.delegate = self
        found.append(Found(id: peripheral.identifier, name: peripheral.name ?? "Headphones", profile: profile.id))
        Task { await self.establish(peripheral.identifier) }
    }

    private func establish(_ id: UUID) async {
        guard let link = links[id], let central else { return }
        do {
            if link.peripheral.state != .connected {
                try await wait(link, timeout: 10) { link.waitingConnect = $0; central.connect(link.peripheral) }
            }
            let services = profiles.map { CBUUID(string: $0.service) }
            try await wait(link, timeout: 8) { link.waitingServices = $0; link.peripheral.discoverServices(services) }
            // The profile whose service it has.
            var picked: (HeadphoneProfile, CBService)?
            for profile in profiles {
                if let service = link.peripheral.services?.first(where: { $0.uuid == CBUUID(string: profile.service) }) {
                    picked = (profile, service)
                    break
                }
            }
            guard let picked else { throw LinkError.noChannel }
            let (profile, service) = picked
            let fresh = Link(link.peripheral, profile)
            links[id] = fresh
            update(id) { $0.profile = profile.id }
            try await wait(fresh, timeout: 8) {
                fresh.waitingCharacteristics = $0
                fresh.peripheral.discoverCharacteristics(profile.characteristics.map(CBUUID.init(string:)), for: service)
            }
            fresh.candidates = profile.characteristics.compactMap { uuid in
                service.characteristics?.first {
                    $0.uuid == CBUUID(string: uuid) && $0.properties.contains(.notify)
                        && ($0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse))
                }
            }
            // The first channel that answers the profile's probe is the one.
            for candidate in fresh.candidates {
                fresh.channel = candidate
                fresh.pieces.reset()
                do {
                    if !candidate.isNotifying {
                        try await wait(fresh, timeout: 5) {
                            fresh.waitingNotify = $0
                            fresh.peripheral.setNotifyValue(true, for: candidate)
                        }
                    }
                    if let probe = profile.probe {
                        _ = try await ask(fresh, try HeadphoneProfile.bytes(probe.send), ok: probe.ok)
                    }
                    break
                } catch {
                    fresh.channel = nil
                    fresh.peripheral.setNotifyValue(false, for: candidate)
                }
            }
            guard fresh.channel != nil else { throw LinkError.noChannel }
            await readAll(id)
        } catch {
            update(id) { $0.problem = error.localizedDescription }
        }
    }

    /// Every control the profile names, read again.
    func readAll(_ id: UUID) async {
        guard let link = links[id], link.channel != nil else { return }
        var values: [String: Int] = [:]
        var named: [String: [HeadphoneProfile.Choice]] = [:]
        for control in link.profile.controls {
            if let value = try? await read(link, control.read) { values[control.id] = value }
            if let more = control.more {
                var extra: [HeadphoneProfile.Choice] = []
                for slot in more.from...max(more.from, more.to) {
                    guard let asked = try? HeadphoneProfile.bytes(more.send, n: slot),
                          let payload = try? await ask(link, asked, ok: more.ok, timeout: 1.2),
                          let name = HeadphoneProfile.slotName(more, slot: slot, payload) else { continue }
                    extra.append(.init(value: slot, label: name))
                }
                named[control.id] = extra
            }
        }
        update(id) {
            $0.values = values
            $0.named = named
            $0.ready = true
            $0.problem = values.isEmpty ? "The headphones didn't answer any of their controls." : nil
        }
    }

    /// Changes CONTROL to VALUE, and reads it back where the profile says.
    func set(_ id: UUID, control: String, value: Int) async throws {
        guard let link = links[id] else { throw LinkError.gone }
        guard let wanted = link.profile.controls.first(where: { $0.id == control }),
              let write = wanted.write else {
            throw LinkError.unknown("That can't be changed on these headphones.")
        }
        _ = try await ask(link, try HeadphoneProfile.bytes(write.send, v: value), ok: write.ok, timeout: 4)
        if write.readAfter, let after = try? await read(link, wanted.read) {
            update(id) { $0.values[control] = after }
        } else {
            update(id) { $0.values[control] = value }
        }
    }

    private func read(_ link: Link, _ read: HeadphoneProfile.Read) async throws -> Int {
        let payload = try await ask(link, try HeadphoneProfile.bytes(read.send), ok: read.ok)
        guard let value = HeadphoneProfile.value(read, payload) else { throw LinkError.unknown("An answer Flash couldn't read.") }
        return value
    }

    // One ask at a time on a link: its pieces written in order, then the
    // answer waited for. The answer is listened for before the first piece
    // goes, so a quick one is never missed.
    private func ask(_ link: Link, _ data: Data, ok: [Int], timeout: TimeInterval = 3) async throws -> Data {
        guard let channel = link.channel, link.peripheral.state == .connected else { throw LinkError.gone }
        var tries = 0
        while link.busy {
            tries += 1
            if tries > 100 { throw LinkError.busy }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        link.busy = true
        defer { link.busy = false }
        let pause = link.profile.spacing - Date().timeIntervalSince(link.lastSent)
        if pause > 0 { try await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000)) }
        let pieces = try link.profile.pieces(data)
        let withResponse = channel.properties.contains(.write)
        link.serial += 1
        let serial = link.serial
        return try await withCheckedThrowingContinuation { (go: CheckedContinuation<Data, Error>) in
            link.waitingReply = (data, ok, go, serial)
            Task { @MainActor in
                do {
                    for piece in pieces {
                        link.lastSent = Date()
                        if withResponse {
                            try await self.wait(link, timeout: 3) {
                                link.waitingWrite = $0
                                link.peripheral.writeValue(piece, for: channel, type: .withResponse)
                            }
                        } else {
                            link.peripheral.writeValue(piece, for: channel, type: .withoutResponse)
                        }
                    }
                } catch {
                    self.endReply(link, serial, error)
                    return
                }
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                self.endReply(link, serial, LinkError.timedOut)
            }
        }
    }

    /// Ends LINK's wait for the answer to ask SERIAL, if it still waits.
    private func endReply(_ link: Link, _ serial: Int, _ error: Error) {
        guard let waiting = link.waitingReply, waiting.serial == serial else { return }
        link.waitingReply = nil
        waiting.go.resume(throwing: error)
    }

    private func wait(_ link: Link, timeout: TimeInterval,
                      _ start: (CheckedContinuation<Void, Error>) -> Void) async throws {
        let limit = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.finish(link, LinkError.timedOut)
        }
        defer { limit.cancel() }
        try await withCheckedThrowingContinuation { start($0) }
    }

    /// Ends whatever LINK waits on, with ERROR, or as done when nil.
    private func finish(_ link: Link, _ error: Error?) {
        let waiting: CheckedContinuation<Void, Error>?
        if let c = link.waitingConnect {
            waiting = c
            link.waitingConnect = nil
        } else if let c = link.waitingServices {
            waiting = c
            link.waitingServices = nil
        } else if let c = link.waitingCharacteristics {
            waiting = c
            link.waitingCharacteristics = nil
        } else if let c = link.waitingNotify {
            waiting = c
            link.waitingNotify = nil
        } else {
            waiting = link.waitingWrite
            link.waitingWrite = nil
        }
        if let error { waiting?.resume(throwing: error) } else { waiting?.resume() }
    }

    private func update(_ id: UUID, _ change: (inout Found) -> Void) {
        guard let index = found.firstIndex(where: { $0.id == id }) else { return }
        change(&found[index])
        changed?()
    }

    // Answers ------------------------------------------------------------

    private func heard(_ link: Link, _ value: Data) {
        guard let waiting = link.waitingReply else { return }
        do {
            guard let whole = try link.pieces.take(value, segmented: link.profile.segment > 0),
                  let payload = try link.profile.answer(to: waiting.asked, ok: waiting.ok, in: whole) else { return }
            link.waitingReply = nil
            waiting.go.resume(returning: payload)
        } catch HeadphoneProfile.Problem.refused {
            link.waitingReply = nil
            waiting.go.resume(throwing: LinkError.refused)
        } catch {
            // A broken piece: the next whole answer may still be ours.
        }
    }
}

extension HeadphoneLinks: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            switch central.state {
            case .poweredOn:
                state = .on
                look()
            case .unauthorized: state = .unauthorized
            case .unsupported: state = .unsupported
            case .poweredOff: state = .poweredOff
            default: state = .waiting
            }
            if central.state != .poweredOn {
                links = [:]
                found = []
            }
            changed?()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            if let link = links[peripheral.identifier] { finish(link, nil) }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            if let link = links[peripheral.identifier] { finish(link, error ?? LinkError.gone) }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                                    error: Error?) {
        MainActor.assumeIsolated {
            guard let link = links[peripheral.identifier] else { return }
            finish(link, LinkError.gone)
            if let waiting = link.waitingReply {
                link.waitingReply = nil
                waiting.go.resume(throwing: LinkError.gone)
            }
            links[peripheral.identifier] = nil
            found.removeAll { $0.id == peripheral.identifier }
            changed?()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            if let link = links[peripheral.identifier] { finish(link, error) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService,
                                error: Error?) {
        MainActor.assumeIsolated {
            if let link = links[peripheral.identifier] { finish(link, error) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                                error: Error?) {
        MainActor.assumeIsolated {
            if let link = links[peripheral.identifier] { finish(link, error) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic,
                                error: Error?) {
        MainActor.assumeIsolated {
            if let link = links[peripheral.identifier] { finish(link, error) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic,
                                error: Error?) {
        MainActor.assumeIsolated {
            guard error == nil, let link = links[peripheral.identifier],
                  characteristic.uuid == link.channel?.uuid, let value = characteristic.value else { return }
            heard(link, value)
        }
    }

    nonisolated func peripheralDidUpdateName(_ peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            update(peripheral.identifier) { $0.name = peripheral.name ?? $0.name }
        }
    }
}
