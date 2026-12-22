import Foundation
import SwiftUI
import WidgetKit
#if canImport(UIKit)
import UIKit
#endif

// The same file is in the iPhone app and the watch app: one widget from
// Flash, drawn natively on both.

/// Where the app and its widgets keep what they share: the app group when
/// the build has one, else each side's own.
enum WidgetStore {
    static var store: UserDefaults {
        #if os(watchOS)
        return ClockSnapshot.store
        #else
        return Snapshot.store
        #endif
    }
}

/// The link the phone's widgets read Flash's widgets with: every address
/// that Flash has and a key that reads widgets and nothing else.
///
/// A widget runs apart from the app. Without an app group (a free Apple
/// account can't always sign one in) it can't see the app's sign-in, so
/// it is handed this link instead: by the app, through the group when the
/// build has one, or pasted once into a widget's Edit Widget. After that
/// every widget on the phone reads with it.
struct WidgetLink: Equatable {
    var addresses: [String]
    var key: String
    /// The one widget the link is for; "" when it reads any.
    var widget: String = ""

    /// flash://widgets?a=http://...&a=https://...&k=KEY&w=ID
    init?(_ text: String) {
        guard let parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "flash", parts.host?.lowercased() == "widgets" else { return nil }
        let items = parts.queryItems ?? []
        addresses = items.filter { $0.name == "a" }.compactMap(\.value).filter { !$0.isEmpty }
        key = items.first { $0.name == "k" }?.value ?? ""
        widget = items.first { $0.name == "w" }?.value ?? ""
        if addresses.isEmpty || key.isEmpty { return nil }
    }

    init(addresses: [String], key: String, widget: String = "") {
        self.addresses = addresses
        self.key = key
        self.widget = widget
    }

    var text: String {
        var parts = URLComponents()
        parts.scheme = "flash"
        parts.host = "widgets"
        var items = addresses.map { URLQueryItem(name: "a", value: $0) }
        items.append(URLQueryItem(name: "k", value: key))
        if !widget.isEmpty { items.append(URLQueryItem(name: "w", value: widget)) }
        parts.queryItems = items
        return parts.string ?? ""
    }

    /// The same link, for no one widget: what is kept.
    var forAny: WidgetLink { WidgetLink(addresses: addresses, key: key) }

    static let savedKey = "widgets.link"

    /// The link kept where this side can read it: the app group when the
    /// build has one, else this side's own (the widgets keep their own).
    static var saved: WidgetLink? {
        WidgetStore.store.string(forKey: savedKey).flatMap(WidgetLink.init)
    }

    func save() {
        let kept = forAny.text
        if WidgetStore.store.string(forKey: Self.savedKey) != kept {
            WidgetStore.store.set(kept, forKey: Self.savedKey)
        }
    }
}

/// One widget Flash made, as Flash serves it: each of its sizes already
/// filled in with its data.
struct MadeWidget: Identifiable, Equatable {
    var id: String
    var name: String
    var about: String
    var sizes: [String]
    var tint: String
    var background: String
    var icon: String
    var open: String
    var updated: Date
    /// How often to ask again, in minutes.
    var refresh: Int
    var views: [String: JSON]

    init(_ json: JSON) {
        id = json["id"].string
        name = json["name"].string
        about = json["about"].string
        sizes = json["sizes"].array.map(\.string)
        tint = json["tint"].string
        background = json["background"].string
        icon = json["icon"].string
        open = json["open"].string
        updated = Date(timeIntervalSince1970: json["updated"].double)
        refresh = max(15, json["refresh"].int)
        views = json["views"].object
    }

    /// The size names Flash uses: small, medium, large, circular,
    /// rectangular, inline.
    func view(_ size: String) -> JSON {
        if let found = views[size] { return found }
        let nearest: [String: [String]] = [
            "small": ["medium", "large", "rectangular", "circular"],
            "medium": ["large", "small", "rectangular"],
            "large": ["medium", "small", "rectangular"],
            "circular": ["small", "rectangular", "medium"],
            "rectangular": ["small", "medium", "inline", "circular"],
            "inline": ["rectangular", "small", "circular", "medium"],
        ]
        for other in nearest[size] ?? [] {
            if let found = views[other] { return found }
        }
        return views.values.first ?? .dict(["type": .text("text"), "text": .text(name)])
    }

    /// The app's own links: flash:// on the phone, flashwatch:// on the
    /// watch.
    static var scheme: String {
        #if os(watchOS)
        return "flashwatch"
        #else
        return "flash"
        #endif
    }

    /// Where a tap goes.
    var link: URL {
        let home = URL(string: "\(Self.scheme)://app")!
        if open == "new" { return URL(string: "\(Self.scheme)://new")! }
        if open.hasPrefix("ask:") {
            var parts = URLComponents(string: "\(Self.scheme)://new")!
            parts.queryItems = [URLQueryItem(name: "text", value: String(open.dropFirst(4)))]
            return parts.url ?? home
        }
        if open.hasPrefix("chat:") {
            return URL(string: "\(Self.scheme)://chat/\(String(open.dropFirst(5)))") ?? home
        }
        if open.hasPrefix("http://") || open.hasPrefix("https://") {
            var parts = URLComponents(string: "\(Self.scheme)://open")!
            parts.queryItems = [URLQueryItem(name: "u", value: open)]
            return parts.url ?? home
        }
        return home
    }

    /// Whether any of its views shows the time, which then needs a fresh
    /// look every minute.
    var showsTime: Bool {
        views.values.contains { Self.hasTime($0) }
    }

    private static func hasTime(_ element: JSON) -> Bool {
        if element["type"].string == "clock" && element["style"].string == "time" { return true }
        return element["items"].array.contains { hasTime($0) }
    }

    static let sample = MadeWidget(.dict([
        "id": .text("sample"), "name": .text("Bitcoin"), "tint": .text("orange"),
        "sizes": .list([.text("small"), .text("medium")]), "refresh": .num(30),
        "views": .dict(["small": .dict([
            "type": .text("stack"),
            "items": .list([
                .dict(["type": .text("text"), "text": .text("BTC"), "style": .text("caption")]),
                .dict(["type": .text("value"), "value": .text("97,123"), "unit": .text("$"),
                       "trend": .text("+1.2%")]),
            ]),
        ])]),
    ]))
}

/// Reading Flash's widgets with a widget link: every address at once, the
/// first to answer wins, so a link with the home Wi-Fi and the tailnet
/// works at home and away.
enum WidgetFeed {
    enum Problem: LocalizedError {
        case unreachable
        case refused(String)

        var errorDescription: String? {
            switch self {
            case .unreachable: return "Can't reach Flash right now."
            case .refused(let why): return why
            }
        }
    }

    static func fetch(_ link: WidgetLink, only: String = "", timeout: TimeInterval = 8) async throws -> [MadeWidget] {
        let tries = link.addresses.prefix(8).compactMap { address -> URL? in
            var parts = URLComponents(string: address.hasSuffix("/") ? String(address.dropLast()) : address)
            parts?.path = "/api/widgets/feed"
            var items = [URLQueryItem(name: "k", value: link.key)]
            if !only.isEmpty { items.append(URLQueryItem(name: "w", value: only)) }
            parts?.queryItems = items
            return parts?.url
        }
        guard !tries.isEmpty else { throw Problem.unreachable }
        return try await withThrowingTaskGroup(of: [MadeWidget]?.self) { group in
            for url in tries {
                group.addTask { try await WidgetFeed.one(url, timeout: timeout) }
            }
            var refusal: Problem?
            while let result = await group.nextResult() {
                switch result {
                case .success(let found?):
                    group.cancelAll()
                    return found
                case .failure(let problem as Problem):
                    if case .refused = problem { refusal = problem }
                default:
                    continue
                }
            }
            throw refusal ?? Problem.unreachable
        }
    }

    private static func one(_ url: URL, timeout: TimeInterval) async throws -> [MadeWidget]? {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("FlashWidgets/1.0 iOS", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        let json = JSON.parse(data)
        let fromFlash = (http?.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased().contains("json")
        guard fromFlash else { return nil }
        if http?.statusCode == 403 {
            let said = json["error"].string
            throw Problem.refused(said.isEmpty ? "This widget link no longer works." : said)
        }
        guard (200..<300).contains(http?.statusCode ?? 0) else { return nil }
        let found = json["widgets"].array.map(MadeWidget.init)
        Self.keep(data, only: url.query?.contains("w=") == true)
        return found
    }

    private static let cacheKey = "widgets.feed"

    /// What Flash last served, all of it, to draw while it can't be reached.
    private static func keep(_ data: Data, only: Bool) {
        guard !only else { return }
        WidgetStore.store.set(data, forKey: cacheKey)
    }

    /// What the app heard from Flash itself (its "widgets" command), kept
    /// for the widgets to draw without asking.
    static func keep(shown: JSON) {
        guard case .list = shown,
              let data = try? JSONSerialization.data(withJSONObject: ["widgets": shown.plain]) else { return }
        WidgetStore.store.set(data, forKey: cacheKey)
    }

    static func kept() -> [MadeWidget] {
        guard let data = WidgetStore.store.data(forKey: cacheKey) else { return [] }
        return JSON.parse(data)["widgets"].array.map(MadeWidget.init)
    }
}

// Drawing --------------------------------------------------------------------------------

extension JSON {
    /// As JSONSerialization writes it.
    var plain: Any {
        switch self {
        case .null: return NSNull()
        case .flag(let b): return b
        case .num(let n): return n
        case .text(let t): return t
        case .list(let items): return items.map(\.plain)
        case .dict(let fields): return fields.mapValues(\.plain)
        }
    }
}

/// Colours by the names Flash gives them.
enum WidgetColour {
    static func named(_ name: String, tint: Color) -> Color? {
        switch name.lowercased() {
        case "", "primary": return nil
        case "secondary": return .secondary
        case "tint": return tint
        case "red": return .red
        case "orange": return .orange
        case "yellow": return .yellow
        case "green": return .green
        case "mint": return .mint
        case "teal": return .teal
        case "blue": return .blue
        case "indigo": return .indigo
        case "purple": return .purple
        case "pink": return .pink
        case "brown": return .brown
        case "gray": return .gray
        case "white": return .white
        case "black": return .black
        default: return hex(name)
        }
    }

    static func hex(_ text: String) -> Color? {
        let digits = text.hasPrefix("#") ? String(text.dropFirst()) : text
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return Color(red: Double((value >> 16) & 0xFF) / 255,
                     green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }

    static func tint(of widget: MadeWidget) -> Color {
        named(widget.tint, tint: .blue) ?? .blue
    }
}

/// The sizes Flash names, and what each is for.
enum WidgetSize {
    static let small = ["circular", "rectangular", "inline", "corner"]

    /// A Lock Screen's or a watch face's: drawn in the system's own tones.
    static func isAccessory(_ size: String) -> Bool { small.contains(size) }

    /// $12, 12 km, 40%.
    static func withUnit(_ value: String, _ unit: String) -> String {
        if unit.isEmpty { return value }
        if ["$", "€", "£", "¥", "₹", "₩", "₿"].contains(unit) { return unit + value }
        return ["%", "°"].contains(unit) ? value + unit : value + " " + unit
    }
}

/// A widget Flash made, drawn at SIZE (Flash's size names). The app's
/// list, the Home Screen, the Lock Screen and the watch all draw it with
/// this.
struct MadeWidgetView: View {
    let widget: MadeWidget
    let size: String
    var now: Date = .now

    var body: some View {
        let tint = WidgetColour.tint(of: widget)
        let tree = widget.view(size)
        switch size {
        case "inline":
            InlineWords(element: tree, now: now)
        case "corner":
            CornerView(element: tree, tint: tint, now: now)
        case "circular":
            WidgetElement(element: tree, tint: tint, size: size, now: now)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        default:
            WidgetElement(element: tree, tint: tint, size: size, now: now)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// A watch face's corner: a small thing in it, and words or a gauge along
/// the edge of the face.
private struct CornerView: View {
    let element: JSON
    let tint: Color
    let now: Date

    var body: some View {
        let center = element["type"].string == "corner" ? element["center"] : element
        let edge = element["edge"]
        WidgetElement(element: center, tint: tint, size: "corner", now: now)
            .widgetLabel {
                if edge["type"].string == "progress" {
                    let total = edge["total"].double > 0 ? edge["total"].double : 1
                    Gauge(value: min(max(edge["value"].double, 0), total), in: 0...total) {
                        Text("")
                    }
                    .tint(tint)
                } else {
                    Text(InlineWords.words(edge.object.isEmpty ? center : edge))
                }
            }
    }
}

/// The Lock Screen's one line: the first words, value or countdown in it.
private struct InlineWords: View {
    let element: JSON
    let now: Date

    var body: some View {
        if let countdown = Self.first(element, "countdown"), let date = WidgetElement.date(countdown["to"].string) {
            let label = countdown["label"].string
            if label.isEmpty {
                Text(date, style: .relative)
            } else {
                Text("\(label) \(Text(date, style: .relative))")
            }
        } else {
            Text(Self.words(element))
        }
    }

    static func first(_ element: JSON, _ kind: String) -> JSON? {
        if element["type"].string == kind { return element }
        for item in element["items"].array {
            if let found = first(item, kind) { return found }
        }
        return nil
    }

    static func words(_ element: JSON) -> String {
        switch element["type"].string {
        case "text": return element["text"].string
        case "value":
            return [element["label"].string,
                    WidgetSize.withUnit(element["value"].string, element["unit"].string),
                    element["trend"].string]
                .filter { !$0.isEmpty }.joined(separator: " ")
        case "progress":
            let total = max(element["total"].double, 0.000_001)
            return [element["label"].string, "\(Int((element["value"].double / total * 100).rounded()))%"]
                .filter { !$0.isEmpty }.joined(separator: " ")
        case "list":
            return element["items"].array.first.map { $0["title"].string.isEmpty ? $0.string : $0["title"].string } ?? ""
        case "corner":
            return words(element["edge"].object.isEmpty ? element["center"] : element["edge"])
        default:
            return element["items"].array.map(words).filter { !$0.isEmpty }.prefix(2).joined(separator: " · ")
        }
    }
}

/// One element of a widget, and what is inside it.
struct WidgetElement: View {
    let element: JSON
    let tint: Color
    var size = "small"
    var now: Date = .now

    private var small: Bool { WidgetSize.isAccessory(size) }
    /// The round ones, where everything sits in the middle.
    private var round: Bool { size == "circular" || size == "corner" }

    var body: some View {
        content
    }

    private func colour(_ fallback: Color? = nil) -> Color? {
        WidgetColour.named(element["color"].string, tint: tint) ?? fallback
    }

    @ViewBuilder private var content: some View {
        switch element["type"].string {
        case "stack": stack
        case "text": text
        case "value": value
        case "icon": icon
        case "progress": progress
        case "list": list
        case "bars": bars
        case "countdown": countdown
        case "clock": clock
        case "corner":
            WidgetElement(element: element["center"], tint: tint, size: size, now: now)
        case "spacer": Spacer(minLength: 0)
        case "divider": Divider().opacity(0.5)
        default: EmptyView()
        }
    }

    // ----- stacks -----

    @ViewBuilder private var stack: some View {
        let items = element["items"].array
        let spacing = CGFloat(element["spacing"] == .null ? (small ? 2 : 8) : element["spacing"].int)
        if element["axis"].string == "h" {
            let align: VerticalAlignment = element["align"].string == "top" ? .top
                : element["align"].string == "bottom" ? .bottom : .center
            HStack(alignment: align, spacing: spacing) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    WidgetElement(element: item, tint: tint, size: size, now: now)
                }
            }
        } else {
            let align: HorizontalAlignment = round || element["align"].string == "center" ? .center
                : element["align"].string == "trailing" ? .trailing : .leading
            VStack(alignment: align, spacing: spacing) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    WidgetElement(element: item, tint: tint, size: size, now: now)
                }
            }
        }
    }

    // ----- words and numbers -----

    /// The size of the one big thing: a number, a countdown.
    private var bigSize: CGFloat {
        switch size {
        case "circular", "corner": return 17
        case "rectangular": return 26
        case "medium", "large": return 44
        default: return 38
        }
    }

    private var font: Font {
        switch element["style"].string {
        case "big": return .system(size: bigSize, weight: .bold, design: .rounded)
        case "title": return .system(small ? .headline : .title2, design: .rounded).weight(.bold)
        case "headline": return small ? .headline : .system(.headline, design: .rounded)
        case "caption": return .caption.weight(.semibold)
        case "mono": return .system(.footnote, design: .monospaced)
        default: return small ? .body : .subheadline
        }
    }

    private var text: some View {
        let caption = element["style"].string == "caption"
        return Text(element["text"].string)
            .font(font)
            .foregroundStyle(colour(caption ? .secondary : nil) ?? .primary)
            .lineLimit(element["lines"].int > 0 ? element["lines"].int : (element["style"].string == "big" ? 1 : 3))
            .minimumScaleFactor(0.6)
            .multilineTextAlignment(round ? .center : .leading)
    }

    private var value: some View {
        let unit = element["unit"].string
        let before = ["$", "€", "£", "¥", "₹", "₩", "₿"].contains(unit)
        let trend = element["trend"].string
        return VStack(alignment: round ? .center : .leading, spacing: small ? 0 : 3) {
            if !element["label"].string.isEmpty {
                Text(element["label"].string)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                if before && !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: bigSize * 0.55, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                Text(element["value"].string)
                    .font(.system(size: bigSize, weight: .bold, design: .rounded))
                    .foregroundStyle(colour() ?? .primary)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.35)
                if !before && !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: bigSize * 0.42, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            if !trend.isEmpty && !round {
                let down = trend.hasPrefix("-")
                Label(trend, systemImage: down ? "arrow.down.right" : "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(down ? Color.red : Color.green)
                    .lineLimit(1)
            }
        }
    }

    private var icon: some View {
        let symbol = element["symbol"].string.isEmpty ? "circle.fill" : element["symbol"].string
        let given = CGFloat(element["size"].int)
        return Image(systemName: symbol)
            .font(.system(size: given > 0 ? (small ? min(given, 16) : given) : (small ? 13 : 17), weight: .semibold))
            .foregroundStyle(colour(tint) ?? tint)
            .symbolRenderingMode(.hierarchical)
            .widgetAccentable()
    }

    // ----- rings, bars, lists -----

    @ViewBuilder private var progress: some View {
        let total = element["total"].double > 0 ? element["total"].double : 1
        let got = min(max(element["value"].double, 0), total)
        let share = got / total
        let label = element["label"].string
        let fill = colour(tint) ?? tint
        let symbol = element["symbol"].string
        let percent = "\(Int((share * 100).rounded()))%"
        if element["style"].string == "ring" {
            if small {
                Gauge(value: got, in: 0...total) {
                    Text(label)
                } currentValueLabel: {
                    if symbol.isEmpty {
                        Text(percent)
                    } else {
                        Image(systemName: symbol)
                    }
                }
                .gaugeStyle(.accessoryCircularCapacity)
                .tint(fill)
                .widgetAccentable()
            } else {
                let across: CGFloat = size == "large" ? 120 : size == "medium" ? 100 : 86
                let line: CGFloat = across * 0.12
                VStack(spacing: 6) {
                    ZStack {
                        Circle().stroke(fill.opacity(0.18), lineWidth: line)
                        Circle()
                            .trim(from: 0, to: share)
                            .stroke(fill, style: StrokeStyle(lineWidth: line, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .widgetAccentable()
                        VStack(spacing: 0) {
                            if !symbol.isEmpty {
                                Image(systemName: symbol).font(.system(size: across * 0.16, weight: .semibold)).foregroundStyle(fill)
                            }
                            Text(percent)
                                .font(.system(size: across * 0.22, weight: .bold, design: .rounded))
                                .contentTransition(.numericText())
                        }
                    }
                    .frame(width: across, height: across)
                    if !label.isEmpty {
                        Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        } else if small {
            Gauge(value: got, in: 0...total) {
                Text(label)
            }
            .gaugeStyle(.accessoryLinearCapacity)
            .tint(fill)
            .widgetAccentable()
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if !label.isEmpty {
                        Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Text(percent).font(.caption.weight(.bold)).foregroundStyle(fill)
                }
                GeometryReader { space in
                    ZStack(alignment: .leading) {
                        Capsule().fill(fill.opacity(0.18))
                        Capsule()
                            .fill(fill)
                            .frame(width: max(8, space.size.width * share))
                            .widgetAccentable()
                    }
                }
                .frame(height: 8)
            }
        }
    }

    private var list: some View {
        let most = element["max"].int > 0 ? element["max"].int : (small ? 2 : 5)
        let rows = Array(element["items"].array.prefix(most))
        let checks = element["checks"].bool
        let mark = colour(tint) ?? tint
        return VStack(alignment: .leading, spacing: small ? 1 : 7) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                let title = row["title"].string.isEmpty ? row.string : row["title"].string
                let detail = row["detail"].string
                let done = row["done"].bool
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    if checks {
                        Image(systemName: done ? "checkmark.circle.fill" : "circle")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(done ? mark : Color.secondary)
                            .widgetAccentable()
                    } else if !small {
                        Circle().fill(mark).frame(width: 6, height: 6).widgetAccentable()
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(small ? .body : .subheadline.weight(.medium))
                            .strikethrough(checks && done)
                            .foregroundStyle(checks && done ? Color.secondary : Color.primary)
                            .lineLimit(1)
                        if !detail.isEmpty && !small {
                            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
        }
    }

    private var bars: some View {
        let values = element["values"].array.map(\.double)
        let labels = element["labels"].array.map(\.string)
        let top = max(values.max() ?? 1, 0.000_001)
        let fill = colour(tint) ?? tint
        let tall: CGFloat = small ? 22 : (size == "large" ? 70 : 46)
        return HStack(alignment: .bottom, spacing: small ? 2 : 5) {
            ForEach(Array(values.enumerated()), id: \.offset) { index, number in
                VStack(spacing: 4) {
                    Capsule()
                        .fill(index == values.count - 1 ? fill : fill.opacity(0.45))
                        .frame(height: max(4, CGFloat(number / top) * tall))
                        .widgetAccentable()
                    if index < labels.count && !small {
                        Text(labels[index]).font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxHeight: tall + (labels.isEmpty || small ? 0 : 16), alignment: .bottom)
    }

    // ----- time -----

    static func date(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if let found = ISO8601DateFormatter().date(from: trimmed) { return found }
        for pattern in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
            let reader = DateFormatter()
            reader.locale = Locale(identifier: "en_US_POSIX")
            reader.timeZone = .current
            reader.dateFormat = pattern
            if let found = reader.date(from: trimmed) { return found }
        }
        return nil
    }

    @ViewBuilder private var countdown: some View {
        let label = element["label"].string
        let big = Font.system(size: bigSize, weight: .bold, design: .rounded)
        VStack(alignment: round ? .center : .leading, spacing: small ? 0 : 3) {
            if !label.isEmpty {
                Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
            }
            if let date = Self.date(element["to"].string) {
                switch element["style"].string {
                case "timer":
                    Text(date, style: .timer)
                        .font(big).monospacedDigit()
                        .foregroundStyle(colour() ?? .primary)
                        .multilineTextAlignment(round ? .center : .leading)
                case "date":
                    Text(date, style: .date).font(.headline).foregroundStyle(colour() ?? .primary)
                case "days":
                    let days = max(0, Calendar.current.dateComponents(
                        [.day], from: Calendar.current.startOfDay(for: now),
                        to: Calendar.current.startOfDay(for: date)).day ?? 0)
                    if round {
                        VStack(spacing: -2) {
                            Text("\(days)").font(big).foregroundStyle(colour() ?? .primary)
                            Text(days == 1 ? "DAY" : "DAYS").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                        }
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("\(days)").font(big).foregroundStyle(colour() ?? .primary)
                                .contentTransition(.numericText())
                            Text(days == 1 ? "day" : "days").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        }
                    }
                default:
                    Text(date, style: .relative)
                        .font(.system(size: small ? 17 : 24, weight: .bold, design: .rounded))
                        .foregroundStyle(colour() ?? .primary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                }
            } else {
                Text(element["to"].string).font(.headline)
            }
        }
    }

    @ViewBuilder private var clock: some View {
        switch element["style"].string {
        case "date":
            Text(now, format: .dateTime.month(.wide).day()).font(.headline).foregroundStyle(colour() ?? .primary)
        case "weekday":
            Text(now, format: .dateTime.weekday(.wide)).font(.headline).foregroundStyle(colour() ?? .primary)
        default:
            Text(now, format: .dateTime.hour().minute())
                .font(.system(size: bigSize, weight: .bold, design: .rounded))
                .foregroundStyle(colour() ?? .primary)
        }
    }
}

/// A widget's background, as Flash names it: the system's own (plain),
/// its tint, dark or light. On the watch, the Smart Stack shows it as a
/// wash of the tint.
struct MadeWidgetBackground: View {
    let widget: MadeWidget

    var body: some View {
        let tint = WidgetColour.tint(of: widget)
        #if os(watchOS)
        LinearGradient(colors: [tint.opacity(widget.background == "tint" ? 0.55 : 0.32), tint.opacity(0.1)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
        #else
        switch widget.background {
        case "tint":
            LinearGradient(colors: [tint, tint.opacity(0.72)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        case "dark":
            LinearGradient(colors: [Color(white: 0.16), Color(white: 0.07)],
                           startPoint: .top, endPoint: .bottom)
        case "light": Color.white
        default: Color(uiColor: .systemBackground)
        }
        #endif
    }

    /// The colours drawn over it: light text on the tint and dark.
    var scheme: ColorScheme? {
        #if os(watchOS)
        return .dark
        #else
        switch widget.background {
        case "tint", "dark": return .dark
        case "light": return .light
        default: return nil
        }
        #endif
    }
}
