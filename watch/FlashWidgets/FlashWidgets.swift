import SwiftUI
import WidgetKit

/// Flash on the watch face: the spark on your wrist with its Message and
/// Call shortcuts, and Talk. Timers and alarms are the watch's own.
@main
struct FlashWidgets: WidgetBundle {
    var body: some Widget {
        CompanionWidget()
        CompanionMessageWidget()
        CompanionCallWidget()
        TalkWidget()
    }
}
