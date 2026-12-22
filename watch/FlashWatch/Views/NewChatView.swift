import SwiftUI
import WatchKit

/// What New chat opens: where the chat works, whether it is kept, and how
/// far it may go on its own, each as a row of circles; then the first
/// message, spoken or typed.
struct NewChatSheet: View {
    /// The project picked when it opens, "" for none.
    var project = ""
    let started: (String) -> Void
    @EnvironmentObject private var flash: Flash
    @Environment(\.dismiss) private var dismiss
    @State private var picked = ""
    @State private var incognito = false
    @State private var mode: Mode = .ask
    @State private var model = ""
    @State private var ready = false
    @State private var starting = false
    @State private var problem: String?

    private var modes: [Mode] {
        Mode.allCases.filter { $0 != .ultra || flash.ultraAllowed || flash.mode == .ultra }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                projectPart
                privatePart
                modePart
                modelPart
                askButton
                if let problem {
                    Text(problem)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 6)
        }
        .navigationTitle("New chat")
        .onAppear {
            guard !ready else { return }
            ready = true
            picked = project
            mode = flash.mode
            model = flash.newChatModel
        }
        // Flash's models, to show the picked one's name and account.
        .task { _ = try? await flash.models() }
    }

    // Project --------------------------------------------------------

    private var projectPart: some View {
        VStack(alignment: .leading, spacing: 6) {
            Heading(title: "Project", value: flash.project(picked)?.shownName ?? "None")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    CircleChoice(symbol: "tray", on: picked.isEmpty, label: "No project") {
                        picked = ""
                    }
                    ForEach(flash.projects) { found in
                        CircleChoice(letter: String(found.shownName.prefix(1)).uppercased(),
                                     on: picked == found.id, label: found.shownName) {
                            picked = found.id
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // Private --------------------------------------------------------

    private var privatePart: some View {
        VStack(alignment: .leading, spacing: 6) {
            Heading(title: "Private chat",
                    value: incognito ? "Not kept, nothing learned" : "Off")
            CircleChoice(symbol: incognito ? "eye.slash.fill" : "eye.slash",
                         on: incognito, label: incognito ? "Private chat on" : "Private chat off") {
                incognito.toggle()
            }
        }
    }

    // Permission mode ------------------------------------------------

    private var modePart: some View {
        VStack(alignment: .leading, spacing: 6) {
            Heading(title: "Permission", value: mode.name)
            HStack(spacing: 6) {
                ForEach(modes) { each in
                    CircleChoice(symbol: each.icon, on: mode == each, label: each.name) {
                        mode = each
                    }
                }
            }
            Text(mode.meaning)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // Model ----------------------------------------------------------

    private var modelPart: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Model")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            NavigationLink {
                ModelPickerView(title: "Model", selected: model) { model = $0 }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "cpu")
                        .foregroundStyle(.secondary)
                    ModelName(model: model, choices: flash.modelChoices ?? ModelChoices())
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityLabel("Model: \(model.isEmpty ? "Flash's default" : (flash.modelChoices ?? ModelChoices()).spoken(model))")
        }
    }

    // The first message ----------------------------------------------

    private var askButton: some View {
        TextFieldLink(prompt: Text("Ask Flash")) {
            HStack(spacing: 8) {
                if starting {
                    ProgressView().frame(width: 18)
                } else {
                    Image(systemName: "mic.fill")
                }
                Text(starting ? "Starting" : "Ask Flash")
                Spacer(minLength: 0)
            }
        } onSubmit: { text in
            Task { await start(text) }
        }
        .tint(.accentColor)
        .disabled(starting)
    }

    private func start(_ text: String) async {
        starting = true
        problem = nil
        defer { starting = false }
        do {
            let id = try await flash.startChat(text, project: picked, incognito: incognito, mode: mode, model: model)
            WKInterfaceDevice.current().play(.start)
            dismiss()
            started(id)
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// A part's name, and what is picked in it.
private struct Heading: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            Text(value)
                .font(.footnote)
                .lineLimit(1)
        }
    }
}

/// One choice as a clean circle: filled with the accent when picked, a
/// quiet ring when not.
struct CircleChoice: View {
    var symbol = ""
    var letter = ""
    let on: Bool
    let label: String
    var size: CGFloat = 32
    let pick: () -> Void

    var body: some View {
        Button {
            WKInterfaceDevice.current().play(.click)
            pick()
        } label: {
            ZStack {
                Circle()
                    .fill(on ? Color.accentColor : Color.white.opacity(0.12))
                Circle()
                    .strokeBorder(on ? Color.clear : Color.white.opacity(0.18), lineWidth: 1)
                Group {
                    if symbol.isEmpty {
                        Text(letter)
                            .font(.system(size: size * 0.45, weight: .semibold, design: .rounded))
                    } else {
                        Image(systemName: symbol)
                            .font(.system(size: size * 0.42, weight: .semibold))
                    }
                }
                .foregroundStyle(on ? Color.black.opacity(0.85) : Color.primary)
            }
            .frame(width: size, height: size)
            .animation(.easeOut(duration: 0.15), value: on)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
