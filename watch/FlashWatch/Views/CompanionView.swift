import SwiftUI
import WatchKit

/// The spark on your wrist, on top of the first screen: its glow, what it
/// is doing, and Message and Call. A tap on it opens its messages.
struct CompanionCard: View {
    let spark: Spark
    @EnvironmentObject private var flash: Flash
    @EnvironmentObject private var calls: Calls
    @State private var problem: String?

    /// Rows of the list it sits in: the spark, then its buttons, so a tap
    /// on a button never opens the spark's messages too.
    var body: some View {
        Group {
            NavigationLink(value: Route.team(Companion.team(spark))) {
                HStack(spacing: 10) {
                    Glow(name: spark.name, color: spark.color, size: 46, working: spark.answering)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(spark.name)
                            .font(.headline)
                            .lineLimit(1)
                        if spark.answering {
                            Dots(color: spark.color)
                        } else {
                            Text(spark.doing)
                                .font(.caption2)
                                .foregroundStyle(spark.needsYou ? Color.orange : Color.secondary)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 6)
            }

            // Lined up with the glow above, never centred.
            HStack(spacing: 10) {
                TextFieldLink(prompt: Text("Message \(spark.name)")) {
                    RoundIcon(icon: "mic.fill", color: spark.color)
                } onSubmit: { text in
                    Task { await message(text) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Message \(spark.name)")

                Button {
                    Task { await calls.place(spark) }
                } label: {
                    RoundIcon(icon: "phone.fill", color: .green)
                }
                .buttonStyle(.plain)
                .disabled(calls.showing)
                .accessibilityLabel("Call \(spark.name)")

                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .listRowBackground(Color.clear)

            if let problem {
                Text(problem)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .listRowBackground(Color.clear)
            }
        }
    }

    private func message(_ text: String) async {
        do {
            try await flash.say(text, team: Companion.team(spark))
            problem = nil
            WKInterfaceDevice.current().play(.success)
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// A button's face: a symbol on a round of colour.
struct RoundIcon: View {
    let icon: String
    let color: Color
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(.black.opacity(0.8))
            .frame(width: size, height: size)
            .background(color, in: Circle())
    }
}

/// Opened from the watch face's Message shortcut: one tap to speak to the
/// spark, then its messages.
struct CompanionMessageSheet: View {
    let spark: Spark
    let sent: () -> Void
    @EnvironmentObject private var flash: Flash
    @Environment(\.dismiss) private var dismiss
    @State private var sending = false
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Glow(name: spark.name, color: spark.color, size: 40, working: spark.answering)
                    Text(spark.name)
                        .font(.headline)
                        .lineLimit(1)
                }

                TextFieldLink(prompt: Text("Message \(spark.name)")) {
                    HStack(spacing: 8) {
                        if sending {
                            ProgressView().frame(width: 18)
                        } else {
                            Image(systemName: "mic.fill")
                        }
                        Text(sending ? "Sending" : "Speak")
                        Spacer(minLength: 0)
                    }
                } onSubmit: { text in
                    Task { await send(text) }
                }
                .tint(spark.color)
                .disabled(sending)

                if let problem {
                    Text(problem)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private func send(_ text: String) async {
        sending = true
        defer { sending = false }
        do {
            try await flash.say(text, team: Companion.team(spark))
            WKInterfaceDevice.current().play(.success)
            dismiss()
            sent()
        } catch {
            problem = error.localizedDescription
        }
    }
}
