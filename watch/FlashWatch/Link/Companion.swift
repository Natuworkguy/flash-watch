import SwiftUI
import WidgetKit

/// The spark you keep on your wrist: on top of the first screen, with
/// Message and Call, and on the watch face as three shortcuts. Picked in
/// Settings; until then, the first spark by name.
enum Companion {
    /// The spark picked, "" for the first by name, "none" for no spark.
    static let pref = "companionSpark"
    static let none = "none"
    /// Flash opens on the spark face, rather than the lists.
    static let facePref = "openOnSparkFace"

    /// The spark on the wrist now, if there is one.
    @MainActor
    static func spark(in flash: Flash) -> Spark? {
        let picked = UserDefaults.standard.string(forKey: pref) ?? ""
        if picked == none { return nil }
        if let found = flash.spark(picked) { return found }
        return flash.sparks.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }.first
    }

    /// Its direct messages: what the spark says to you, and you to it.
    static func team(_ spark: Spark) -> String { "dm-\(spark.id)" }

    /// Tells the widgets, when what they show has changed.
    @MainActor
    static func keep(_ flash: Flash) {
        var now = CompanionSnapshot()
        if let spark = spark(in: flash) {
            now = CompanionSnapshot(id: spark.id, name: spark.name, colour: spark.colour,
                                    doing: spark.doing, working: spark.answering)
        }
        // Before the first answer the watch knows no sparks: what was
        // saved stays, rather than blanking the watch face.
        if now.isEmpty, !flash.loaded { return }
        guard now != CompanionSnapshot.load() else { return }
        now.save()
        for kind in CompanionSnapshot.kinds {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
    }
}
