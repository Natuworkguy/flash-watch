import Foundation
import WidgetKit

/// The widgets Flash made, brought to the watch: the app asks Flash for
/// them now and then and keeps them in the app group, with the widget
/// link, so the watch face and the Smart Stack draw them without asking,
/// and ask Flash themselves when they can.
@MainActor
enum WidgetsOnWrist {
    static var lastAsked: Date = .distantPast
    static var lastShown = Data()

    /// Asked at most every few minutes: a widget changes no faster on the
    /// face than the watch lets it be drawn.
    static let every: TimeInterval = 5 * 60
}

extension Flash {
    func refreshWidgets(force: Bool = false) async {
        guard force || Date.now.timeIntervalSince(WidgetsOnWrist.lastAsked) > WidgetsOnWrist.every else { return }
        WidgetsOnWrist.lastAsked = .now
        // A Flash from before widgets, or a member's sign-in: nothing to keep.
        guard let answer = try? await run({ try await $0.command("widgets") }) else { return }
        if let link = WidgetLink(answer["link"].string) { link.save() }
        let shown = answer["shown"]
        let data = (try? JSONSerialization.data(withJSONObject: shown.plain, options: [.sortedKeys])) ?? Data()
        guard data != WidgetsOnWrist.lastShown else { return }
        WidgetsOnWrist.lastShown = data
        WidgetFeed.keep(shown: shown)
        WidgetCenter.shared.reloadTimelines(ofKind: "flash.made")
        WidgetCenter.shared.invalidateConfigurationRecommendations()
    }
}
