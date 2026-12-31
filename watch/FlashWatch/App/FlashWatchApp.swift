import SwiftUI
import WatchKit
import UserNotifications

@main
struct FlashWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchDelegate.self) private var appDelegate
    @StateObject private var flash = Flash()
    @StateObject private var speaker = Speaker.shared
    @StateObject private var calls = Calls.shared

    init() {
        UserDefaults.standard.register(defaults: [
            Prefs.readAloud: false,
            Prefs.flashVoice: true,
            Prefs.shortReplies: true,
            Prefs.notifyReplies: true,
            Prefs.notifyFlash: true,
            Prefs.shareLocation: false,
            Prefs.flashEar: true,
            Prefs.handsFree: true,
            Prefs.leaveToPhone: true,
        ])
        UNUserNotificationCenter.current().delegate = NoteDelegate.shared
        Notes.register()
        Task { @MainActor in
            Siri.app = WatchSiri.shared
            // The names of sparks and flows, for Siri to know by ear.
            FlashShortcuts.updateAppShortcutParameters()
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(flash)
                .environmentObject(speaker)
                .environmentObject(calls)
        }
        // With the app closed, watchOS wakes it now and then: what Flash
        // had to say since shows as notifications.
        .backgroundTask(.appRefresh(Notes.refreshID)) {
            let flash = await Flash()
            await Notes.check(flash)
            await Notes.schedule()
        }
    }
}

/// watchOS opens the app at the second the wrist's own alarm is set for: it
/// rings it (WristAlarm).
final class WatchDelegate: NSObject, WKApplicationDelegate {
    func handle(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        MainActor.assumeIsolated { WristAlarm.shared.adopt(extendedRuntimeSession) }
    }
}

/// Pairing until there is a computer to talk to, then Flash.
struct RootView: View {
    @EnvironmentObject private var flash: Flash
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var calls: Calls
    @ObservedObject private var wrist = WristAlarm.shared

    var body: some View {
        Group {
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "FlashDemo") {
                home.onAppear { flash.showDemo() }
            } else if flash.pairing == nil {
                NavigationStack { PairView() }
            } else {
                home
            }
            #else
            if flash.pairing == nil {
                NavigationStack { PairView() }
            } else {
                home
            }
            #endif
        }
        // A spark calling rings over whatever is on screen, and the call
        // stays there until it is over.
        .fullScreenCover(isPresented: .constant(calls.showing)) {
            CallView()
                .environmentObject(flash)
                .environmentObject(calls)
        }
        // Calls are looked for while the app is open, wrist down too.
        .task(id: phase) {
            guard phase != .background else { return }
            await calls.watch(flash)
        }
        // Headphones on the watch, told to Flash, while the app is open.
        .task(id: phase) {
            guard phase == .active, flash.pairing != nil else { return }
            await Headphones.shared.watch(flash)
        }
        .onChange(of: phase) {
            if phase == .background, flash.pairing != nil { Notes.schedule() }
            if phase == .active, flash.pairing != nil {
                Locator.shared.update(flash)
                Battery.report(flash)
            }
        }
    }

    private var home: some View {
        HomeView()
            // The watch's own alarm, ringing with the app open: watchOS puts up its alert only with the app closed,
            // so the same Stop and Snooze come up here, as an alert of the system's own.
            .alert(wrist.showing ?? "", isPresented: Binding(
                get: { wrist.showing != nil && !calls.showing },
                set: { _ in }
            )) {
                Button("Stop") { wrist.press("stop") }
                Button("Snooze") { wrist.press("snooze") }
            }
    }
}

/// Where a tap goes.
enum Route: Hashable {
    case chat(String)
    case sparks
    case spark(String)
    case teams
    case team(String)
    case chats
    case project(String)
    case briefing
    case settings
    case player
}
