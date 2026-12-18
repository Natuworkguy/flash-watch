import SwiftUI
import WatchKit

/// Flash's timers and alarms: each counting down live with its ring, what
/// rings at the top with Stop and Snooze. Set here or by Flash.
struct ClockView: View {
    @EnvironmentObject private var flash: Flash
    @State private var problem: String?
    @State private var busy = false

    var body: some View {
        List {
            if let problem {
                Text(problem).font(.footnote).foregroundStyle(.red)
            }
            if flash.clock.items.isEmpty {
                Text("No timers or alarms.").foregroundStyle(.secondary)
            }
            ForEach(flash.clock.items) { item in
                ClockRow(item: item, act: act)
            }
            Section {
                NavigationLink { NewTimerView() } label: { Label("New timer", systemImage: "timer") }
                NavigationLink { NewAlarmView() } label: { Label("New alarm", systemImage: "alarm") }
            } footer: {
                Text("Or ask Flash: “set a timer for 10 minutes”.")
            }
        }
        .navigationTitle("Clock")
        .task {
            await flash.refreshClock()
            // Kept fresh while it shows; the rows count the seconds themselves.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                await flash.refreshClock()
            }
        }
    }

    private func act(_ action: String, _ extra: [String: Any] = [:]) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await flash.clockAct(action, extra)
                problem = nil
                WKInterfaceDevice.current().play(.click)
            } catch {
                problem = error.localizedDescription
                WKInterfaceDevice.current().play(.failure)
            }
        }
    }
}

/// One timer or alarm: its ring and time, what it is, and what can be done.
struct ClockRow: View {
    let item: ClockEntry
    let act: (String, [String: Any]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                ClockRing(item: item).frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    big.font(.title3.monospacedDigit().weight(.semibold))
                    Text(sub).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            HStack(spacing: 6) {
                if item.ringing != nil {
                    Button("Snooze") { act("snooze", ["id": item.id]) }.tint(.gray)
                    Button("Stop") { act("stop", ["id": item.id]) }.tint(.orange)
                } else if item.isTimer {
                    Button(item.paused ? "Resume" : "Pause") { act(item.paused ? "resume" : "pause", ["id": item.id]) }
                    Button("+1") { act("add_time", ["id": item.id, "length": "1m"]) }
                    Button(role: .destructive) { act("cancel", ["id": item.id]) } label: { Image(systemName: "xmark") }
                } else {
                    Button(item.on ? "Off" : "On") { act(item.on ? "off" : "on", ["id": item.id]) }
                    Button(role: .destructive) { act("cancel", ["id": item.id]) } label: { Image(systemName: "trash") }
                }
            }
            .buttonStyle(.bordered)
            .font(.caption)
        }
        .padding(.vertical, 2)
        .listRowBackground(item.ringing != nil ? Color.orange.opacity(0.25) : nil)
    }

    @ViewBuilder private var big: some View {
        if item.ringing != nil {
            Text(item.isTimer ? "0:00" : item.time)
        } else if let span = item.span {
            Text(timerInterval: span, countsDown: true)
        } else if item.isTimer {
            Text(ClockSnapshot.clockText(item.remaining))
        } else {
            Text(item.time)
        }
    }

    private var sub: String {
        if item.ringing != nil { return "\(item.title) · ringing" }
        if item.isTimer { return item.paused ? "\(item.title) · paused" : item.title }
        return "\(item.title) · \(item.on ? item.repeatText : "Off")"
    }
}

/// The ring round a timer, filling as it runs, live.
struct ClockRing: View {
    let item: ClockEntry

    var body: some View {
        ZStack {
            if let span = item.span {
                ProgressView(timerInterval: span, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                    .progressViewStyle(.circular)
                    .tint(.orange)
            } else {
                Circle().stroke(Color.white.opacity(0.15), lineWidth: 4)
                Circle()
                    .trim(from: 0, to: item.progress())
                    .stroke(item.ringing != nil ? Color.orange : Color.orange.opacity(item.isTimer ? 1 : 0.6),
                            style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Image(systemName: item.isTimer ? "timer" : "alarm")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }
}

/// Over everything while something rings: what it is, big, how long it
/// has rung, and Stop and Snooze side by side across the screen. The wrist
/// taps and the jingle plays until one is pressed. A turn of the crown
/// mutes it and leaves it on screen; a double tap of the fingers stops it
/// on a watch that has the gesture.
struct RingingView: View {
    @EnvironmentObject private var flash: Flash
    /// Shown in place of what rings, for pictures of the screen.
    var sample: ClockEntry?
    @State private var pulse = false
    @State private var muted = false
    @State private var crown = 0.0

    var body: some View {
        if let item = sample ?? flash.ringingHere.first {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: item.isTimer ? "timer" : "alarm.fill")
                    Text(item.isTimer ? "Timer" : "Alarm")
                    Spacer(minLength: 4)
                    if muted {
                        Image(systemName: "speaker.slash.fill")
                            .accessibilityLabel("Muted")
                    }
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.orange)

                Text(name(item))
                    .font(.title2.weight(.bold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, alignment: .leading)

                rang(item)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 0)

                HStack(spacing: 8) {
                    Button { act("snooze", item) } label: {
                        Label("Snooze", systemImage: "zzz").labelStyle(.iconOnly)
                            .font(.title3.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .tint(.gray)
                    .accessibilityLabel("Snooze")
                    Button { act("stop", item) } label: {
                        Label("Stop", systemImage: "xmark").labelStyle(.iconOnly)
                            .font(.title3.weight(.bold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .tint(.orange)
                    .accessibilityLabel("Stop")
                    .modifier(DoubleTapStops())
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)

                if !muted {
                    Text("Turn the crown to mute")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                RadialGradient(colors: [Color.orange.opacity(muted ? 0.12 : (pulse ? 0.45 : 0.2)), .black],
                               center: .top, startRadius: 4, endRadius: 220)
                    .ignoresSafeArea()
                    .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: pulse)
            }
            .focusable()
            .digitalCrownRotation($crown)
            .onChange(of: crown) {
                if !muted, abs(crown) > 0.3 { mute() }
            }
            .onAppear { pulse = true }
            .task(id: "\(item.id)\(muted)") {
                guard !muted else { return }
                // The jingle with a firm tap, then lighter taps through it,
                // over and over until it is answered or muted.
                while !Task.isCancelled {
                    WKInterfaceDevice.current().play(.notification)
                    let length = Jingle.shared.playOnce()
                    var waited = 0.0
                    while waited + 1.6 < length + 1.2, !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(1.6))
                        waited += 1.6
                        if !Task.isCancelled { WKInterfaceDevice.current().play(.directionUp) }
                    }
                    try? await Task.sleep(for: .seconds(max(1.2, length + 1.2 - waited)))
                }
                Jingle.shared.stop()
            }
            .onChange(of: item.id) { muted = false; crown = 0 }
            .onDisappear { Jingle.shared.stop() }
        }
    }

    private func name(_ item: ClockEntry) -> String {
        let title = item.title.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? (item.isTimer ? "Timer" : "Alarm") : title
    }

    /// "Time's up · 0:42" for a timer, "7:30 · 0:42" for an alarm: the
    /// count is how long it has rung.
    @ViewBuilder private func rang(_ item: ClockEntry) -> some View {
        let head = item.isTimer ? "Time's up" : item.time
        if let since = item.ringing {
            Text(head + " · ") + Text(since, style: .timer)
        } else {
            Text(head)
        }
    }

    private func mute() {
        muted = true
        Jingle.shared.stop()
        WKInterfaceDevice.current().play(.click)
    }

    private func act(_ what: String, _ item: ClockEntry) {
        Jingle.shared.stop()
        Task {
            do {
                try await flash.clockAct(what, ["id": item.id])
            } catch {
                // Flash can't be reached: it still goes quiet here.
                flash.quiet()
            }
        }
    }
}

/// A double tap of the fingers presses Stop, on watches and watchOS
/// versions that have the gesture.
private struct DoubleTapStops: ViewModifier {
    func body(content: Content) -> some View {
        if #available(watchOS 11.0, *) {
            content.handGestureShortcut(.primaryAction)
        } else {
            content
        }
    }
}

/// A timer set by hand: a common length in a tap, or any length down to
/// the second on the wheels (turn one with the Digital Crown). It goes to
/// Flash, so it rings everywhere.
struct NewTimerView: View {
    @EnvironmentObject private var flash: Flash
    @Environment(\.dismiss) private var dismiss
    @State private var minutes = 5
    @State private var seconds = 0
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Picker("Minutes", selection: $minutes) {
                        ForEach(0..<600, id: \.self) { Text("\($0) min").tag($0) }
                    }
                    Picker("Seconds", selection: $seconds) {
                        ForEach(0..<60, id: \.self) { Text("\($0) sec").tag($0) }
                    }
                }
                .pickerStyle(.wheel)
                .frame(height: 70)
                Button("Start") { start(minutes * 60 + seconds) }
                    .tint(.orange)
                    .disabled(minutes * 60 + seconds == 0)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach([1, 3, 5, 10, 15, 30], id: \.self) { quick in
                        Button("\(quick) min") { start(quick * 60) }
                    }
                }
                if let problem { Text(problem).font(.footnote).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Timer")
    }

    private func start(_ length: Int) {
        Task {
            do {
                try await flash.clockAct("timer", ["length": "\(length)s"])
                WKInterfaceDevice.current().play(.success)
                dismiss()
            } catch {
                problem = ClockSetProblem.words(error)
                WKInterfaceDevice.current().play(.failure)
            }
        }
    }
}

/// An alarm set by hand: its hour and minute, once or on weekdays.
struct NewAlarmView: View {
    @EnvironmentObject private var flash: Flash
    @Environment(\.dismiss) private var dismiss
    @State private var hour = 7
    @State private var minute = 0
    @State private var weekdays = false
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 4) {
                    Picker("Hour", selection: $hour) {
                        ForEach(0..<24, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
                    }
                    Picker("Minute", selection: $minute) {
                        ForEach(0..<60, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
                    }
                }
                .frame(height: 60)
                Toggle("Weekdays", isOn: $weekdays)
                Button("Set alarm") { save() }.tint(.orange)
                if let problem { Text(problem).font(.footnote).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Alarm")
    }

    private func save() {
        Task {
            do {
                try await flash.clockAct("alarm", ["at": String(format: "%02d:%02d", hour, minute),
                                                   "days": weekdays ? "weekdays" : ""])
                WKInterfaceDevice.current().play(.success)
                dismiss()
            } catch {
                problem = ClockSetProblem.words(error)
                WKInterfaceDevice.current().play(.failure)
            }
        }
    }
}

enum ClockSetProblem {
    /// An older Flash on the computer still says only it sets them.
    static func words(_ error: Error) -> String {
        let said = error.localizedDescription
        return said.contains("Ask Flash") ? "Restart Flash on your computer so it has this, then try again." : said
    }
}
