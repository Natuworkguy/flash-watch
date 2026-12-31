import SwiftUI
import WatchKit

/// Every model Flash offers, to pick one: Flash's default first, then the
/// pinned ones, then each service once (its accounts as small capsules that
/// only change which account's models show), each other provider, and the
/// host's own. Picking a model is the only thing that changes anything.
struct ModelPickerView: View {
    let title: String
    /// The model picked now, "" for Flash's default.
    let selected: String
    let pick: (String) -> Void

    @EnvironmentObject private var flash: Flash
    @Environment(\.dismiss) private var dismiss
    @State private var browsed: [String: String] = [:]
    @State private var loading = false
    @State private var problem: String?

    private var choices: ModelChoices { flash.modelChoices ?? ModelChoices() }

    var body: some View {
        let menu = choices.menu(selected: selected, browsed: browsed)
        List {
            Section {
                row("", title: "Flash's default",
                    note: choices.current.isEmpty ? "" : choices.spoken(choices.current))
            }
            if !menu.pinned.isEmpty {
                Section {
                    ForEach(menu.pinned, id: \.self) { model in
                        row(model, title: choices.shortName(model), account: choices.account(for: model))
                    }
                } header: {
                    Text("Pinned")
                }
            }
            ForEach(menu.groups) { group in
                Section {
                    if group.accounts.count > 1 {
                        accountChips(group)
                    }
                    ForEach(group.models, id: \.self) { model in
                        row(model, title: ModelRoute.name(model))
                    }
                    if !group.aside.isEmpty {
                        Text(group.aside)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .listRowBackground(Color.clear)
                    }
                    if group.switching {
                        Text("Pick a model to switch to this account.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .listRowBackground(Color.clear)
                    }
                } header: {
                    HStack(spacing: 6) {
                        Text(group.title)
                        if group.accounts.count == 1, let account = group.shown {
                            AccountBadge(account: account)
                        }
                    }
                }
            }
            if loading, choices.all.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().frame(width: 18)
                    Text("Asking Flash...").font(.footnote)
                }
                .listRowBackground(Color.clear)
            }
            if let problem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(title)
        .task { await load() }
    }

    /// A service's accounts, one capsule each; the filled one's models show.
    private func accountChips(_ group: ModelMenu.Group) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(group.accounts) { account in
                    let on = group.shown == account
                    Button {
                        WKInterfaceDevice.current().play(.click)
                        browsed[group.name] = account.provider
                    } label: {
                        Text(account.label)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .foregroundStyle(on ? Color.black.opacity(0.85) : Color.primary)
                            .background(Capsule().fill(on ? Color.accentColor : Color.white.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel([account.label, account.detail, account.isDefault == true ? "default" : ""]
                        .filter { !$0.isEmpty }.joined(separator: ", "))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.vertical, 2)
        }
        .listRowBackground(Color.clear)
    }

    private func row(_ route: String, title: String, note: String = "",
                     account: ModelAccount? = nil) -> some View {
        let why: String? = route.isEmpty ? nil : choices.unavailable[route]
        let on = selected == route
        let spoken = note.isEmpty ? choices.spoken(route) : "\(title), \(note)"
        return Button {
            WKInterfaceDevice.current().play(.click)
            pick(route)
            dismiss()
        } label: {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.footnote)
                        .foregroundStyle(why == nil ? Color.primary : Color.secondary)
                        .lineLimit(2)
                    if let why {
                        Text(why)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    } else if !note.isEmpty {
                        Text(note)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                if let account {
                    AccountBadge(account: account)
                }
                Spacer(minLength: 4)
                if on {
                    Image(systemName: "checkmark")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
        .disabled(why != nil && !on)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            try await flash.models()
            problem = nil
        } catch {
            if flash.modelChoices == nil { problem = error.localizedDescription }
        }
    }
}

/// An account's short name, small, beside a model's name.
struct AccountBadge: View {
    let account: ModelAccount

    var body: some View {
        Text(account.label)
            .font(.system(size: 10, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(Color(red: 0.83, green: 0.65, blue: 0.17))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.yellow.opacity(0.14)))
            .fixedSize()
    }
}

/// What a model row on another screen says: the model's own name, or
/// Flash's default, with its account's badge.
struct ModelName: View {
    let model: String
    let choices: ModelChoices

    var body: some View {
        HStack(spacing: 4) {
            Text(model.isEmpty ? "Flash's default" : choices.shortName(model))
                .font(.footnote)
                .lineLimit(1)
            if let account = choices.account(for: model) {
                AccountBadge(account: account)
            }
        }
    }
}
