import SwiftUI
import WatchKit

/// What Flash plays itself on the computer, or what a music app there
/// plays: enough to show it and drive it from the wrist.
struct NowPlaying: Equatable {
    var title: String
    var artist: String
    var art: URL?
    var paused: Bool
    var starting: Bool
    var live: Bool
    /// 0 to 100.
    var volume: Double
    var position: Double
    var duration: Double
    /// When POSITION was true.
    var at: Date
    var canSeek: Bool
    var hasNext: Bool
    var hasPrevious: Bool
    /// Where it plays: "this computer", a device's name, the speakers.
    var place: String

    /// NOW as Flash sends it; nil when nothing plays.
    init?(_ now: JSON, skew: TimeInterval = 0) {
        let title = now["title"].string
        guard !title.isEmpty else { return nil }
        self.title = title
        artist = now["artist"].string
        let cover = now["art"].string
        art = cover.hasPrefix("https://") ? URL(string: cover) : nil
        paused = now["paused"].bool
        starting = now["starting"].bool
        live = now["live"].bool
        volume = now["volume"].double
        position = now["position"].double
        duration = now["duration"].double
        let when = now["at"].double
        at = when > 0 ? Date(timeIntervalSince1970: when + skew) : Date()
        canSeek = now["can_seek"].bool
        hasNext = now["has_next"].bool
        hasPrevious = now["has_previous"].bool
        place = now["where"].string
    }

    /// The same song in the same state, wherever it is in it: Flash
    /// stamps every answer anew, which alone is no change to redraw for.
    static func == (a: NowPlaying, b: NowPlaying) -> Bool {
        let now = Date()
        return a.title == b.title && a.artist == b.artist && a.art == b.art && a.paused == b.paused
            && a.starting == b.starting && a.live == b.live && a.volume == b.volume
            && a.duration == b.duration && a.canSeek == b.canSeek && a.hasNext == b.hasNext
            && a.hasPrevious == b.hasPrevious && a.place == b.place
            && abs(a.position(at: now) - b.position(at: now)) < 2
    }

    /// Seconds in at DATE, counting on while it plays.
    func position(at date: Date) -> Double {
        guard !paused, !starting else { return position }
        let moved = position + date.timeIntervalSince(at)
        return duration > 0 ? min(duration, moved) : moved
    }
}

/// The remote: what plays on the computer, play and pause, the song
/// before and after, and the volume on the Digital Crown, with a tick on
/// the wrist for each step. A double tap of your fingers plays or pauses.
struct PlayerView: View {
    @EnvironmentObject private var flash: Flash
    /// The crown's volume, sent once it settles.
    @State private var volume = 50.0
    @State private var turning = false
    @State private var settle: Task<Void, Never>?
    @State private var problem: String?

    var body: some View {
        Group {
            if let now = flash.playing {
                player(now)
            } else if flash.playerShows == "off" {
                VStack(alignment: .leading, spacing: 12) {
                    Text("The player is off.")
                        .font(.footnote)
                    Text("Music still plays. Ask Flash to pause or stop it.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Button("Turn it on") {
                        Task {
                            do {
                                try await flash.showPlayer()
                                problem = nil
                            } catch { problem = error.localizedDescription }
                        }
                    }
                    if let problem {
                        Text(problem)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "music.note")
                        .font(.title2)
                        .foregroundStyle(Color.accentColor)
                    Text("Nothing is playing on your computer.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Ask Flash to play something.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
            }
        }
        .navigationTitle("Playing")
        .task {
            // Quicker than the lists while it is on screen.
            while !Task.isCancelled {
                await flash.refreshPlaying()
                if !turning, let now = flash.playing { volume = now.volume }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func player(_ now: NowPlaying) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                cover(now)
                VStack(alignment: .leading, spacing: 2) {
                    Text(now.title)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(2)
                    if !now.artist.isEmpty {
                        Text(now.artist)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }

            progress(now)

            HStack(spacing: 8) {
                Button {
                    act("previous")
                } label: {
                    Image(systemName: "backward.fill")
                }
                .frame(width: 40)
                .disabled(!now.hasPrevious)
                .accessibilityLabel("Back")

                Button {
                    act(now.paused ? "resume" : "pause")
                } label: {
                    Image(systemName: now.paused ? "play.fill" : "pause.fill")
                        .font(.title3)
                }
                .frame(width: 52)
                .tint(.accentColor)
                .doubleTapPrimary()
                .accessibilityLabel(now.paused ? "Play" : "Pause")

                Button {
                    act("next")
                } label: {
                    Image(systemName: "forward.fill")
                }
                .frame(width: 40)
                .disabled(!now.hasNext)
                .accessibilityLabel("Next")

                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                Image(systemName: volume < 1 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                ProgressView(value: volume, total: 100)
                    .tint(turning ? Color.accentColor : Color.secondary)
                Text("\(Int(volume.rounded()))")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 24, alignment: .trailing)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Volume \(Int(volume.rounded()))")

            if let problem {
                Text(problem)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            } else if !now.place.isEmpty {
                Label(now.place, systemImage: "hifispeaker")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 6)
        // The Digital Crown turns the computer's volume.
        .focusable()
        .digitalCrownRotation($volume, from: 0, through: 100, by: 2, sensitivity: .low,
                              isContinuous: false, isHapticFeedbackEnabled: true)
        .onChange(of: volume) {
            guard let shown = flash.playing, abs(shown.volume - volume) >= 1 else { return }
            turning = true
            settle?.cancel()
            settle = Task {
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                act("volume", value: volume)
                turning = false
            }
        }
    }

    @ViewBuilder
    private func cover(_ now: NowPlaying) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        if let art = now.art {
            AsyncImage(url: art) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                shape.fill(Color.white.opacity(0.1))
            }
            .frame(width: 40, height: 40)
            .clipShape(shape)
        } else {
            Image(systemName: "music.note")
                .frame(width: 40, height: 40)
                .background(Color.accentColor.opacity(0.25), in: shape)
        }
    }

    @ViewBuilder
    private func progress(_ now: NowPlaying) -> some View {
        if now.starting {
            Text("Starting...")
                .font(.caption2)
                .foregroundStyle(.secondary)
        } else if now.live || now.duration <= 0 {
            Text(now.live ? "Live" : (now.paused ? "Paused" : "Playing"))
                .font(.caption2)
                .foregroundStyle(.secondary)
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let at = now.position(at: context.date)
                VStack(spacing: 2) {
                    ProgressView(value: at, total: now.duration)
                        .tint(Color.accentColor)
                    HStack {
                        Text(Self.clock(at))
                        Spacer(minLength: 4)
                        Text(Self.clock(now.duration))
                    }
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return "\(s / 60):\(String(format: "%02d", s % 60))"
    }

    private func act(_ action: String, value: Double? = nil) {
        Task {
            do {
                try await flash.musicDo(action, value: value)
                problem = nil
                WKInterfaceDevice.current().play(.click)
            } catch {
                problem = error.localizedDescription
                WKInterfaceDevice.current().play(.failure)
            }
        }
    }
}

/// The first screen's row for what plays: its title, and a bar that
/// moves while it plays.
struct PlayingRow: View {
    let now: NowPlaying

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: now.paused ? "pause.circle.fill" : "play.circle.fill")
                .resizable()
                .scaledToFit()
                .frame(width: 24, height: 20)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(now.title)
                    .lineLimit(1)
                if !now.artist.isEmpty {
                    Text(now.artist)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }
}
