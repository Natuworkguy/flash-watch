import Foundation

// What Flash offers to pick from, and which providers are accounts of one
// service, as Flash's "model" answer says.

/// One account of a service, as Flash says: providers that reach the same
/// service (group) through different accounts, each with a short label for
/// its badge. It is only shown. The model picked is always sent by the name
/// Flash lists it with, which says its account when that isn't the default
/// one, so looking at another account never moves a chat.
struct ModelAccount: Hashable, Identifiable {
    /// What stands before the slash in the names of its models.
    let provider: String
    let group: String
    let label: String
    let detail: String
    /// Whether it is its service's default account; nil with none set.
    var isDefault: Bool?
    /// The provider it runs on, to make it the default by.
    var route = ""
    var id: String { provider }
}

/// A model's parts: "example" and "big" for "@example/big"; a host's own
/// model has no provider.
enum ModelRoute {
    static func provider(_ model: String) -> String {
        guard model.hasPrefix("@"), let slash = model.firstIndex(of: "/") else { return "" }
        return String(model[model.index(after: model.startIndex)..<slash])
    }

    static func name(_ model: String) -> String {
        guard !provider(model).isEmpty, let slash = model.firstIndex(of: "/") else { return model }
        return String(model[model.index(after: slash)...])
    }
}

/// What Flash offers to pick from, as its "model" command answers: the
/// models, the pinned ones, which providers are accounts of one service,
/// and which models can't answer here now, and why.
struct ModelChoices: Equatable {
    var current = ""
    var all: [String] = []
    var favorites: [String] = []
    var accounts: [String: ModelAccount] = [:]
    var unavailable: [String: String] = [:]

    init() {}

    init(current: String, all: [String], favorites: [String] = []) {
        self.current = current
        self.all = all
        self.favorites = favorites
    }

    init(_ found: JSON) {
        current = found["model"].string
        all = found["models"].array.map(\.string).filter { !$0.isEmpty }
        favorites = found["favorites"].array.map(\.string).filter { !$0.isEmpty }
        for (provider, info) in found["accounts"].object {
            let group = info["group"].string
            let label = info["label"].string
            guard !provider.isEmpty, !group.isEmpty, !label.isEmpty else { continue }
            // A name that says no account is on the default one, whichever
            // provider it was written with: both are the same account here.
            let route = info["route"].string
            let isDefault: Bool? = info["default"] == .flag(true) ? true
                : info["default"] == .flag(false) ? false : nil
            accounts[provider] = ModelAccount(
                provider: isDefault == true && !route.isEmpty ? route : provider, group: group,
                label: label, detail: info["detail"].string, isDefault: isDefault,
                route: route.isEmpty ? provider : route)
        }
        for (model, note) in found["notes"].object where note["available"] == .flag(false) {
            let why = note["why"].string
            unavailable[model] = why.isEmpty ? "Not available here" : why
        }
    }

    func account(for model: String) -> ModelAccount? {
        let provider = ModelRoute.provider(model)
        return provider.isEmpty ? nil : accounts[provider]
    }

    /// Whether Flash still offers MODEL, or knows where it runs now: a name
    /// from before there was a default account is that account's.
    func offers(_ model: String) -> Bool {
        all.contains(model) || account(for: model)?.isDefault == true
    }

    /// What to say when MODEL is on another account than its service's
    /// default one: "" when it isn't, or there is no default.
    func aside(_ model: String) -> String {
        guard let account = account(for: model), account.isDefault == false,
              let usual = accounts.values.first(where: { $0.group == account.group && $0.isDefault == true })
        else { return "" }
        return "On \(account.label), not your default, \(usual.label)."
    }

    /// MODEL as a picker shows it: an account's model by its own name, with
    /// the account as a badge beside it; any other as it is.
    func shortName(_ model: String) -> String {
        account(for: model) != nil ? ModelRoute.name(model) : model
    }

    /// MODEL in words, for VoiceOver and notes: the service, its name and
    /// the account.
    func spoken(_ model: String) -> String {
        guard let account = account(for: model) else { return model }
        return "@\(account.group)/\(ModelRoute.name(model)) · \(account.label)"
    }

    /// The menu to show: pinned models first, then each service with
    /// accounts (one account's models at a time), then each other provider,
    /// then the host's own. BROWSED is the account looked at in each group,
    /// by group; with none, the account of SELECTED, the model in use, or
    /// the default one.
    func menu(selected: String, browsed: [String: String] = [:]) -> ModelMenu {
        var seen = Set<String>()
        let list = (all + (selected.isEmpty ? [] : [selected])).filter { seen.insert($0).inserted }
        let pinned = favorites.filter { list.contains($0) }
        let rest = list.filter { !pinned.contains($0) }
        let using = account(for: selected)

        var groups: [ModelMenu.Group] = []
        var groupNames: [String] = []
        for model in list {
            if let account = account(for: model), !groupNames.contains(account.group) {
                groupNames.append(account.group)
            }
        }
        for name in groupNames {
            var inGroup: [ModelAccount] = []
            for model in list {
                if let account = account(for: model), account.group == name, !inGroup.contains(account) {
                    inGroup.append(account)
                }
            }
            let shown = inGroup.first { $0.provider == browsed[name] }
                ?? inGroup.first { $0.provider == using?.provider }
                ?? inGroup.first { $0.isDefault == true }
                ?? inGroup.first
            let models = rest.filter { account(for: $0)?.provider == shown?.provider }
            groups.append(ModelMenu.Group(
                id: "account:" + name, name: name, title: "@" + name, accounts: inGroup,
                shown: shown, models: models,
                switching: using?.group == name && using?.provider != shown?.provider,
                aside: using?.group == name ? aside(selected) : ""))
        }

        var providers: [String] = []
        for model in rest where account(for: model) == nil {
            let provider = ModelRoute.provider(model)
            if !provider.isEmpty, !providers.contains(provider) { providers.append(provider) }
        }
        for provider in providers {
            groups.append(ModelMenu.Group(
                id: "provider:" + provider, name: provider, title: "@" + provider,
                accounts: [], shown: nil,
                models: rest.filter { account(for: $0) == nil && ModelRoute.provider($0) == provider },
                switching: false))
        }
        let own = rest.filter { ModelRoute.provider($0).isEmpty }
        if !own.isEmpty {
            groups.append(ModelMenu.Group(id: "host", name: "", title: "On the host", accounts: [],
                                          shown: nil, models: own, switching: false))
        }
        return ModelMenu(pinned: pinned, groups: groups)
    }
}

/// What the picker lists, worked out from ModelChoices.
struct ModelMenu {
    struct Group: Identifiable {
        let id: String
        /// The service's or provider's own name, "" for the host's models.
        let name: String
        let title: String
        /// A service's accounts that have models here; empty for a plain provider.
        let accounts: [ModelAccount]
        /// The account whose models are listed.
        let shown: ModelAccount?
        let models: [String]
        /// The model in use is another account's of this group.
        let switching: Bool
        /// Said when the model in use is not on the default account.
        var aside = ""
    }

    let pinned: [String]
    let groups: [Group]
}
