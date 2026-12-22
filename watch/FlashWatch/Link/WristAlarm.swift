import Foundation
import WatchKit

/// The next of Flash's timers and alarms to ring, as the watch's own alarm:
/// watchOS starts it at its second even with the app closed, taps the wrist
/// over and over and puts up its own alarm alert, with Stop, as the watch's
/// alarms do. watchOS keeps one such alarm for an app at a time, up to 36
/// hours ahead, and lets it be set only while the app is open; the rest ring
/// as notifications. A Stop on the alert is told to Flash, so the computer
/// and the phone stop too; one stopped anywhere else goes quiet here.
@MainActor
final class WristAlarm: NSObject, ObservableObject, WKExtendedRuntimeSessionDelegate {
    static let shared = WristAlarm()

    /// What rings now, by its title, for the alert the open app shows.
    @Published private(set) var showing: String?

    private var session: WKExtendedRuntimeSession?
    /// Which of Flash's it is set for, and when.
    private(set) var planned: (id: String, at: Date)? {
        didSet {
            // Kept, for when watchOS opens the app afresh to ring it.
            if let planned {
                UserDefaults.standard.set(["id": planned.id, "at": planned.at.timeIntervalSince1970],
                                          forKey: Self.plannedKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.plannedKey)
            }
        }
    }
    private static let plannedKey = "wristAlarm.planned"

    override init() {
        super.init()
        if let kept = UserDefaults.standard.dictionary(forKey: Self.plannedKey),
           let id = kept["id"] as? String, let at = kept["at"] as? Double {
            planned = (id, Date(timeIntervalSince1970: at))
        }
    }
    /// Rings now.
    private var ringing = false {
        didSet { if !ringing, showing != nil { showing = nil } }
    }
    /// Ended here: a Stop told to Flash already, or nothing to ring.
    private var endedHere = false
    private var looking: Timer?
    var flash: Flash?
    /// Read by watchOS between taps, off the main thread.
    private let tapping = Flag()

    /// What watchOS allows ahead.
    static let reach: TimeInterval = 36 * 3600

    /// Set for the next of ITEMS that rings, while the app is open; the
    /// one set before is taken back. Returns the id it was set for.
    @discardableResult
    func plan(_ items: [ClockEntry], flash: Flash) -> String? {
        self.flash = flash
        guard !ringing else { return planned?.id }
        let next = items
            .filter { $0.ringing == nil }
            .compactMap { item -> (String, Date)? in
                guard let due = item.due, due.timeIntervalSinceNow > 2, due.timeIntervalSinceNow < Self.reach else {
                    return nil
                }
                return (item.id, due)
            }
            .min { $0.1 < $1.1 }
        if let next, let planned, planned.id == next.0, abs(planned.at.timeIntervalSince(next.1)) < 1,
           session?.state == .scheduled || session?.state == .notStarted {
            return planned.id
        }
        // Set only while the app is in front: watchOS refuses it otherwise.
        guard WKApplication.shared().applicationState == .active else { return planned?.id }
        endedHere = true
        session?.invalidate()
        session = nil
        planned = nil
        guard let next else { return nil }
        let made = WKExtendedRuntimeSession()
        made.delegate = self
        made.start(at: next.1)
        session = made
        planned = (next.0, next.1)
        endedHere = false
        return next.0
    }

    /// Nothing set any more (unpaired, or the iPhone rings them).
    func clear() {
        guard WKApplication.shared().applicationState == .active || ringing else { return }
        endedHere = true
        session?.invalidate()
        session = nil
        planned = nil
        ringing = false
    }

    /// watchOS opened the app for the one set (the app's delegate hands it over).
    func adopt(_ started: WKExtendedRuntimeSession) {
        started.delegate = self
        session = started
    }

    /// Flash's clock as it now stands, while one rings here: stopped or
    /// snoozed anywhere else, it goes quiet here too.
    func heard(_ items: [ClockEntry]) {
        guard ringing, let id = planned?.id else { return }
        let still = items.first { $0.id == id }
        if still == nil || (still?.ringing == nil && (still?.due ?? .distantPast) > Date().addingTimeInterval(5)) {
            end()
        }
    }

    /// Stop or Snooze, pressed on the open app's alert: Flash does it everywhere.
    func press(_ action: String) {
        guard let id = planned?.id else { end(); return }
        let flash = self.flash
        end()
        Task { try? await flash?.clockAct(action, ["id": id]) }
    }

    private func end() {
        endedHere = true
        ringing = false
        tapping.on = false
        looking?.invalidate()
        looking = nil
        session?.invalidate()
        session = nil
        planned = nil
    }

    // ----- watchOS's side -----------------------------------------

    nonisolated func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        let which = ObjectIdentifier(extendedRuntimeSession)
        Task { @MainActor in self.started(which) }
    }

    nonisolated func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {}

    nonisolated func extendedRuntimeSession(_ extendedRuntimeSession: WKExtendedRuntimeSession,
                                            didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason,
                                            error: Error?) {
        let which = ObjectIdentifier(extendedRuntimeSession)
        Task { @MainActor in self.ended(reason, which) }
    }

    private func started(_ which: ObjectIdentifier) {
        guard let started = session, ObjectIdentifier(started) == which else { return }
        let flash = self.flash ?? Flash()
        self.flash = flash
        Task { @MainActor in
            // Looked at once first: one cancelled or moved elsewhere since it was set rings nothing.
            let asked = Date()
            await flash.refreshClock()
            if flash.clockAnsweredAt >= asked, let id = planned?.id {
                let item = flash.clock.items.first { $0.id == id }
                if item == nil || (item?.ringing == nil && (item?.due ?? .distantPast) > Date().addingTimeInterval(5)) {
                    end()
                    return
                }
            }
            ring(started)
        }
    }

    private func ring(_ started: WKExtendedRuntimeSession) {
        ringing = true
        if let id = planned?.id {
            showing = flash?.clock.items.first { $0.id == id }?.title ?? "Timer"
        }
        tapping.on = true
        if let id = planned?.id { Flash.takeBackRing(id) }
        let tapping = self.tapping
        started.notifyUser(hapticType: .notification) { next in
            // Again every two seconds until it is stopped.
            next.pointee = .notification
            return tapping.on ? 2 : 0
        }
        looking?.invalidate()
        looking = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.ringing, let flash = self.flash else { return }
                await flash.refreshClock()
                self.heard(flash.clock.items)
            }
        }
    }

    private func ended(_ reason: WKExtendedRuntimeSessionInvalidationReason, _ which: ObjectIdentifier) {
        // One taken back for a newer one changes nothing.
        guard let gone = session, ObjectIdentifier(gone) == which else { return }
        let was = ringing, id = planned?.id
        looking?.invalidate()
        looking = nil
        ringing = false
        tapping.on = false
        session = nil
        planned = nil
        // Stop pressed on watchOS's alert: Flash stops it everywhere.
        if was, !endedHere, reason != .expired, let id, let flash {
            Task { try? await flash.clockAct("stop", ["id": id]) }
        }
        endedHere = false
    }
}

/// A yes or no that watchOS reads from its own thread.
final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var on: Bool {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}
