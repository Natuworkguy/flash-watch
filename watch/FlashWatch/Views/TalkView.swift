import SwiftUI
import WatchKit

/// Where the app was asked to go from outside it: Siri, a shortcut, the
/// Action button or a watch face shortcut.
@MainActor
final class Launch: ObservableObject {
    static let shared = Launch()
    /// Open straight to talking to Flash.
    @Published var talk = false
}

/// Talking to Flash: it listens as soon as it opens, and what you say
/// starts a new chat, which opens once Flash has it. Flash's own
/// permission mode and no project, as a plain New chat.
struct TalkSheet: View {
    let started: (String) -> Void
    @EnvironmentObject private var flash: Flash
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var ear = Ear.shared
    @State private var heard = ""
    @State private var starting = false
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.headline)
                if !heard.isEmpty {
                    Text(heard)
                        .font(.footnote)
                        .lineLimit(5)
                }
                if let shown = problem ?? (ear.state == .idle ? ear.problem : nil) {
                    Text(shown)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    TalkButton(size: 52, primary: true) { words in
                        Task { await start(words) }
                    }
                    .disabled(starting)
                    Text(hint)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 4)
        }
        .task {
            // Open means listening: nothing to tap first.
            if let words = await ear.listen(flash) { await start(words) }
        }
        .onDisappear { ear.drop() }
    }

    private var title: String {
        if starting { return "Starting..." }
        switch ear.state {
        case .listening: return "Listening"
        case .hearing: return "One moment"
        case .idle: return heard.isEmpty ? "Talk to Flash" : "Heard"
        }
    }

    private var hint: String {
        switch ear.state {
        case .listening: return "Stops by itself when you do. Tap to send now."
        case .hearing: return "Flash is working out the words."
        case .idle: return "Tap, or double tap your fingers, to talk."
        }
    }

    private func start(_ words: String) async {
        heard = words
        starting = true
        defer { starting = false }
        do {
            let id = try await flash.startChat(Mentions.resolve(words, sparks: flash.sparks))
            WKInterfaceDevice.current().play(.success)
            dismiss()
            started(id)
        } catch {
            problem = error.localizedDescription
            WKInterfaceDevice.current().play(.failure)
        }
    }
}
