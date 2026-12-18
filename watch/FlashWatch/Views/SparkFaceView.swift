import SwiftUI
import WatchKit

/// The spark face: the time, the spark on your wrist in its glow, what it
/// is doing, the next timer, and Message and Call. With the wrist down it
/// dims and holds still. Set to open with Flash, and with Flash kept on
/// screen (on the watch: Settings, General, Return to Clock, Flash,
/// Return to App), it stands in for a watch face.
struct SparkFaceView: View {
    /// Back to the rest of Flash.
    let close: () -> Void
    /// The spark's messages.
    let openMessages: (Spark) -> Void
    @EnvironmentObject private var flash: Flash
    @EnvironmentObject private var calls: Calls
    @Environment(\.isLuminanceReduced) private var dimmed
    @AppStorage(Companion.pref) private var companionPick = ""
    @State private var problem: String?
    @State private var sent = false

    private var spark: Spark? {
        _ = companionPick
        return Companion.spark(in: flash)
    }

    var body: some View {
        GeometryReader { space in
            let glow = min(space.size.width * 0.34, 64)
            VStack(alignment: .leading, spacing: 8) {
                time
                Spacer(minLength: 4)
                sparkPart(glow: glow)
                if !dimmed { buttons }
                if let problem, !dimmed {
                    Text(problem)
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 6)
            .padding(.bottom, 4)
        }
        .background(background.ignoresSafeArea())
    }

    // The time ---------------------------------------------------------

    private var time: some View {
        TimelineView(.everyMinute) { context in
            VStack(alignment: .leading, spacing: 2) {
                Text(context.date.formatted(.dateTime.hour().minute()))
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .foregroundStyle(dimmed ? Color.white.opacity(0.7) : Color.white)
                HStack(spacing: 8) {
                    Text(context.date.formatted(.dateTime.weekday(.abbreviated).day()))
                        .textCase(.uppercase)
                        .foregroundStyle(spark?.color ?? .accentColor)
                    if let lead = flash.clock.lead {
                        nextRing(lead)
                    }
                }
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
            }
        }
    }

    /// The timer counting down, or the next alarm.
    @ViewBuilder
    private func nextRing(_ lead: ClockEntry) -> some View {
        HStack(spacing: 3) {
            Image(systemName: lead.isTimer ? "timer" : "alarm")
            if lead.ringing != nil {
                Text("Ringing").foregroundStyle(.orange)
            } else if let span = lead.span {
                Text(timerInterval: span, countsDown: true)
                    .monospacedDigit()
            } else {
                Text(lead.isTimer ? ClockSnapshot.clockText(lead.remaining) : lead.time)
                    .monospacedDigit()
            }
        }
        .foregroundStyle(.secondary)
    }

    // The spark --------------------------------------------------------

    @ViewBuilder
    private func sparkPart(glow: CGFloat) -> some View {
        if let spark {
            Button {
                openMessages(spark)
            } label: {
                HStack(spacing: 10) {
                    Glow(name: spark.name, color: dimmed ? spark.color.opacity(0.55) : spark.color,
                         size: glow, working: spark.answering && !dimmed, still: dimmed)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(spark.name)
                            .font(.headline)
                            .lineLimit(1)
                        if spark.answering, !dimmed {
                            Dots(color: spark.color)
                        } else {
                            Text(sent ? "Sent" : spark.doing)
                                .font(.caption2)
                                .foregroundStyle(spark.needsYou ? Color.orange : Color.secondary)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(spark.name), \(spark.doing). Open messages.")
        } else {
            Text(flash.loaded ? "Pick a spark in Settings, On your wrist." : "Waiting for Flash...")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    /// Message and Call, lined up under the spark, and the way back to
    /// the rest of Flash.
    private var buttons: some View {
        HStack(spacing: 10) {
            if let spark {
                TextFieldLink(prompt: Text("Message \(spark.name)")) {
                    RoundIcon(icon: "mic.fill", color: spark.color, size: 36)
                } onSubmit: { text in
                    Task { await message(text, to: spark) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Message \(spark.name)")

                Button {
                    Task { await calls.place(spark) }
                } label: {
                    RoundIcon(icon: "phone.fill", color: .green, size: 36)
                }
                .buttonStyle(.plain)
                .disabled(calls.showing)
                .accessibilityLabel("Call \(spark.name)")
            }

            Button(action: close) {
                RoundIcon(icon: "square.grid.2x2.fill", color: Color.white.opacity(0.85), size: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Chats and more")

            Spacer(minLength: 0)
        }
    }

    /// A faint wash of the spark's colour from the bottom; black with the
    /// wrist down.
    private var background: some View {
        ZStack {
            Color.black
            if !dimmed, let spark {
                RadialGradient(colors: [spark.color.opacity(0.28), .clear],
                               center: UnitPoint(x: 0.2, y: 1.05),
                               startRadius: 0, endRadius: 220)
            }
        }
    }

    private func message(_ text: String, to spark: Spark) async {
        do {
            try await flash.say(text, team: Companion.team(spark))
            problem = nil
            sent = true
            WKInterfaceDevice.current().play(.success)
            try? await Task.sleep(for: .seconds(4))
            sent = false
        } catch {
            problem = error.localizedDescription
        }
    }
}
