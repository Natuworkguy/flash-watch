import SwiftUI
import WidgetKit

/// The spark on your wrist, on the watch face: three shortcuts, as small
/// as a corner. Its glow opens its messages, Message opens straight to
/// speaking to it, and Call rings it. They read what the app last heard,
/// so they need nothing fetched.
struct CompanionWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FlashCompanion", provider: CompanionProvider()) { entry in
            CompanionFace(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(CompanionSnapshot.openURL)
        }
        .configurationDisplayName("Flash's spark")
        .description("The spark on your wrist, and what it is doing. Tap for its messages.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryCorner, .accessoryInline])
    }
}

struct CompanionMessageWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FlashCompanionMessage", provider: CompanionProvider()) { entry in
            CompanionShortcut(entry: entry, icon: "mic.fill", word: "Message")
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(CompanionSnapshot.messageURL)
        }
        .configurationDisplayName("Message your spark")
        .description("Speak a message to the spark on your wrist.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner])
    }
}

struct CompanionCallWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FlashCompanionCall", provider: CompanionProvider()) { entry in
            CompanionShortcut(entry: entry, icon: "phone.fill", word: "Call")
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(CompanionSnapshot.callURL)
        }
        .configurationDisplayName("Call your spark")
        .description("Call the spark on your wrist.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner])
    }
}

/// Talk to Flash from the watch face: Flash opens listening, and what you
/// say starts a chat.
struct TalkWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FlashTalk", provider: CompanionProvider()) { _ in
            TalkShortcut()
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(CompanionSnapshot.talkURL)
        }
        .configurationDisplayName("Talk to Flash")
        .description("Flash opens listening. Say it, and it starts a chat.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryInline])
    }
}

/// The waveform on a round, "Talk to Flash" around a corner.
struct TalkShortcut: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCorner:
            Image(systemName: "waveform")
                .font(.system(size: 20, weight: .semibold))
                .widgetLabel { Text("Talk to Flash") }
        case .accessoryInline:
            Label("Talk to Flash", systemImage: "waveform")
        default:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 1) {
                    Image(systemName: "waveform")
                        .font(.system(size: 18, weight: .semibold))
                    Text("Talk")
                        .font(.system(size: 9, weight: .semibold))
                        .lineLimit(1)
                }
            }
            .widgetAccentable()
            .accessibilityLabel("Talk to Flash")
        }
    }
}

struct CompanionEntry: TimelineEntry {
    let date: Date
    let spark: CompanionSnapshot
}

struct CompanionProvider: TimelineProvider {
    func placeholder(in context: Context) -> CompanionEntry {
        CompanionEntry(date: .now, spark: CompanionSnapshot(
            id: "sample", name: "Scout", colour: "#d97757", doing: "Idle", working: false))
    }

    func getSnapshot(in context: Context, completion: @escaping (CompanionEntry) -> Void) {
        let saved = CompanionSnapshot.load()
        completion(context.isPreview && saved.isEmpty ? placeholder(in: context) : CompanionEntry(date: .now, spark: saved))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CompanionEntry>) -> Void) {
        // The app reloads these when the spark changes; this is a backstop.
        completion(Timeline(entries: [CompanionEntry(date: .now, spark: CompanionSnapshot.load())],
                            policy: .after(.now.addingTimeInterval(30 * 60))))
    }
}

/// The spark itself: its glow, and in the larger spots its name and what
/// it is doing.
struct CompanionFace: View {
    let entry: CompanionEntry
    @Environment(\.widgetFamily) private var family

    private var spark: CompanionSnapshot { entry.spark }
    private var name: String { spark.isEmpty ? "Flash" : spark.name }
    private var doing: String {
        if spark.isEmpty { return "Pick a spark in Settings" }
        return spark.working ? "Working" : spark.doing
    }

    var body: some View {
        switch family {
        case .accessoryRectangular:
            HStack(spacing: 8) {
                Glow(name: name, color: spark.color, size: 34, working: spark.working, still: true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(.headline)
                        .lineLimit(1)
                    Text(doing)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
        case .accessoryInline:
            Text("\(name): \(doing)")
        case .accessoryCorner:
            Glow(name: name, color: spark.color, size: 26, working: spark.working, still: true)
                .widgetLabel { Text(name) }
        default:
            ZStack {
                AccessoryWidgetBackground()
                Glow(name: name, color: spark.color, size: 36, working: spark.working, still: true)
            }
            .widgetAccentable()
        }
    }
}

/// Message or Call: its symbol on a round, and the word around a corner.
struct CompanionShortcut: View {
    let entry: CompanionEntry
    let icon: String
    let word: String
    @Environment(\.widgetFamily) private var family

    private var name: String { entry.spark.isEmpty ? "Flash" : entry.spark.name }

    var body: some View {
        switch family {
        case .accessoryCorner:
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .widgetLabel { Text("\(word) \(name)") }
        default:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 1) {
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .semibold))
                    Text(word)
                        .font(.system(size: 9, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .widgetAccentable()
            .accessibilityLabel("\(word) \(name)")
        }
    }
}
