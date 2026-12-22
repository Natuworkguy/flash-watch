import AppIntents
import SwiftUI
import WidgetKit

// Made by Flash -----------------------------------------------------------------------------
//
// Any widget Flash made, on the watch face and in the Smart Stack: drawn
// from what the watch app last heard from Flash (kept in the app group),
// and asked of Flash itself with the widget link when the watch can reach
// it. The same widgets, drawn the same way, as on the iPhone.

/// A widget Flash made, as the face's editor lists it.
struct MadeWidgetEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Widget"
    static var defaultQuery = MadeWidgetQuery()

    var id: String
    var name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct MadeWidgetQuery: EntityQuery {
    func entities(for identifiers: [MadeWidgetEntity.ID]) async throws -> [MadeWidgetEntity] {
        let known = Self.known()
        return identifiers.map { id in known.first(where: { $0.id == id }) ?? MadeWidgetEntity(id: id, name: "Widget") }
    }

    func suggestedEntities() async throws -> [MadeWidgetEntity] {
        Self.known()
    }

    /// The ones the watch app last heard of.
    static func known() -> [MadeWidgetEntity] {
        WidgetFeed.kept().map { MadeWidgetEntity(id: $0.id, name: $0.name) }
    }
}

struct PickMadeWidget: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Made by Flash"
    static var description = IntentDescription("Shows a widget Flash made for you.")

    @Parameter(title: "Widget")
    var widget: MadeWidgetEntity?

    init() {}

    init(_ widget: MadeWidgetEntity) {
        self.widget = widget
    }
}

struct MadeEntry: TimelineEntry {
    let date: Date
    let widget: MadeWidget?
}

struct MadeProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> MadeEntry {
        MadeEntry(date: .now, widget: .sample)
    }

    func snapshot(for configuration: PickMadeWidget, in context: Context) async -> MadeEntry {
        let shown = Self.pick(configuration, from: WidgetFeed.kept())
        return MadeEntry(date: .now, widget: shown ?? (context.isPreview ? .sample : nil))
    }

    func timeline(for configuration: PickMadeWidget, in context: Context) async -> Timeline<MadeEntry> {
        var all = WidgetFeed.kept()
        // Fresh from Flash when the watch can reach it; what the app last
        // heard otherwise.
        if let link = WidgetLink.saved, let fresh = try? await WidgetFeed.fetch(link, timeout: 6) {
            all = fresh
        }
        let shown = Self.pick(configuration, from: all)
        let minutes = shown?.refresh ?? 30
        let now = Date.now
        var entries = [MadeEntry(date: now, widget: shown)]
        if let shown, shown.showsTime {
            for step in 1..<min(minutes, 60) {
                entries.append(MadeEntry(date: now.addingTimeInterval(Double(step) * 60), widget: shown))
            }
        }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(Double(minutes) * 60)))
    }

    /// One ready on the face for each widget Flash made, so none needs
    /// picking.
    func recommendations() -> [AppIntentRecommendation<PickMadeWidget>] {
        WidgetFeed.kept().prefix(8).map { widget in
            AppIntentRecommendation(intent: PickMadeWidget(MadeWidgetEntity(id: widget.id, name: widget.name)),
                                    description: Text(widget.name))
        }
    }

    private static func pick(_ configuration: PickMadeWidget, from all: [MadeWidget]) -> MadeWidget? {
        guard let wanted = configuration.widget?.id else { return all.first }
        return all.first(where: { $0.id == wanted })
    }
}

struct MadeByFlashWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "flash.made", intent: PickMadeWidget.self, provider: MadeProvider()) { entry in
            MadeEntryView(entry: entry)
        }
        .configurationDisplayName("Made by Flash")
        .description("A widget you asked Flash for.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct MadeEntryView: View {
    let entry: MadeEntry
    @Environment(\.widgetFamily) private var family

    private var size: String {
        switch family {
        case .accessoryCircular: return "circular"
        case .accessoryRectangular: return "rectangular"
        case .accessoryInline: return "inline"
        case .accessoryCorner: return "corner"
        default: return "rectangular"
        }
    }

    var body: some View {
        if let widget = entry.widget {
            MadeWidgetView(widget: widget, size: size, now: entry.date)
                .widgetURL(widget.link)
                .containerBackground(for: .widget) {
                    // Shown in the Smart Stack; the watch face leaves it out.
                    if family == .accessoryRectangular {
                        MadeWidgetBackground(widget: widget)
                    } else {
                        AccessoryWidgetBackground()
                    }
                }
        } else {
            Group {
                switch family {
                case .accessoryInline:
                    Text("Flash widgets")
                case .accessoryRectangular:
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Flash", systemImage: "bolt.fill").font(.headline)
                        Text("Ask Flash for a widget, then open Flash here once.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                default:
                    Image(systemName: "bolt.fill").font(.title3).widgetAccentable()
                }
            }
            .widgetURL(URL(string: "flashwatch://app"))
            .containerBackground(.fill.tertiary, for: .widget)
        }
    }
}
