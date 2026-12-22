import SwiftUI

/// The spark you keep on your wrist, as the watch last heard it: what the
/// home screen's card and the watch face shortcuts show. The app writes it
/// to the app group when the spark or what it does changes; the widgets
/// only read it.
struct CompanionSnapshot: Codable, Equatable {
    var id: String = ""
    var name: String = ""
    var colour: String = ""
    var doing: String = ""
    var working: Bool = false

    var isEmpty: Bool { id.isEmpty }

    /// The spark's colour, or Flash's orange.
    var color: Color { Self.color(hex: colour) ?? Color(red: 0.85, green: 0.47, blue: 0.34) }

    /// "#d97757", or the three-digit kind.
    static func color(hex: String) -> Color? {
        var text = hex.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("#") else { return nil }
        text.removeFirst()
        if text.count == 3 { text = text.map { "\($0)\($0)" }.joined() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        return Color(
            red: Double((value >> 16) & 0xff) / 255,
            green: Double((value >> 8) & 0xff) / 255,
            blue: Double(value & 0xff) / 255
        )
    }

    // ----- kept in the app group, so the widgets can read it -----
    static let key = "companion"

    static func load() -> CompanionSnapshot {
        guard let data = ClockSnapshot.store.data(forKey: key),
              let found = try? JSONDecoder().decode(CompanionSnapshot.self, from: data) else { return CompanionSnapshot() }
        return found
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            ClockSnapshot.store.set(data, forKey: Self.key)
        }
    }

    /// The widgets' kinds, to reload when the spark changes.
    static let kinds = ["FlashCompanion", "FlashCompanionMessage", "FlashCompanionCall"]

    /// Where each shortcut on the watch face opens the app.
    static let openURL = URL(string: "flashwatch://companion")!
    static let messageURL = URL(string: "flashwatch://companion/message")!
    static let callURL = URL(string: "flashwatch://companion/call")!
    /// Flash, open and listening.
    static let talkURL = URL(string: "flashwatch://talk")!
}

/// A spark's glow: a round of its colour, lit from one side, with its
/// initial. It breathes slowly, and while the spark works a brighter
/// light runs round its edge. Still when Reduce Motion is on, and in a
/// widget, which shows it at rest.
struct Glow: View {
    let name: String
    let color: Color
    var size: CGFloat = 44
    var working = false
    var still = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if still || reduceMotion {
            figure(breath: 0, turn: .degrees(-40))
        } else {
            TimelineView(.animation(minimumInterval: 1 / 24)) { time in
                let t = time.date.timeIntervalSinceReferenceDate
                figure(breath: sin(t * 2 * .pi / 3.2),
                       turn: .degrees((t * (working ? 160 : 40)).truncatingRemainder(dividingBy: 360)))
            }
        }
    }

    private func figure(breath: Double, turn: Angle) -> some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [color.opacity(1), color.opacity(0.75)],
                        center: UnitPoint(x: 0.35, y: 0.3),
                        startRadius: 0, endRadius: size * 0.7))
            // A light on the edge: it drifts, and runs while working.
            Circle()
                .trim(from: 0, to: working ? 0.32 : 0.18)
                .stroke(Color.white.opacity(working ? 0.85 : 0.45),
                        style: StrokeStyle(lineWidth: max(1.5, size * 0.05), lineCap: .round))
                .rotationEffect(turn)
                .padding(size * 0.06)
            Text(name.prefix(1).uppercased())
                .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
                .foregroundStyle(.black.opacity(0.78))
        }
        .frame(width: size, height: size)
        .scaleEffect(1 + 0.035 * breath)
        .accessibilityHidden(true)
    }
}

/// Three dots that rise and fall in turn: Flash typing or thinking.
/// Drawn from the clock, not a repeating animation, so it costs little and
/// never stutters when the list redraws. At rest with Reduce Motion on.
struct Dots: View {
    var color: Color = .secondary
    var size: CGFloat = 5
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            row { _ in 0.6 }
        } else {
            TimelineView(.animation(minimumInterval: 1 / 24)) { time in
                let t = time.date.timeIntervalSinceReferenceDate
                row { index in
                    // Each dot a third of a beat behind the one before.
                    let phase = (t / 1.1 - Double(index) * 0.18).truncatingRemainder(dividingBy: 1)
                    let lift = phase < 0.5 ? sin(phase * 2 * .pi) : 0
                    return max(0, lift)
                }
            }
        }
    }

    private func row(_ lift: (Int) -> Double) -> some View {
        let lifts = (0..<3).map(lift)
        return HStack(spacing: size * 0.8) {
            ForEach(0..<3, id: \.self) { index in
                let up = lifts[index]
                Circle()
                    .fill(color)
                    .frame(width: size, height: size)
                    .opacity(0.45 + 0.55 * up)
                    .offset(y: -size * 0.6 * up)
            }
        }
        .frame(height: size * 1.8, alignment: .bottom)
        .accessibilityLabel("Working")
    }
}
