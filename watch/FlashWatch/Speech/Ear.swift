import AVFoundation
import SwiftUI
import WatchKit

/// Talking to Flash with no keyboard: the watch's microphone records what
/// you say, and Flash's own listening model on your computer turns it
/// into words, the same one its page and voice mode use. It stops by
/// itself once you stop talking.
@MainActor
final class Ear: NSObject, ObservableObject {
    static let shared = Ear()

    enum State: Equatable {
        case idle
        /// The microphone is on.
        case listening
        /// Flash is working out the words.
        case hearing
    }

    @Published private(set) var state: State = .idle
    /// How loud it is now, 0 to 1: what the rings around the mic show.
    @Published private(set) var level: Double = 0
    /// Why the last listen came to nothing, while that is worth saying.
    @Published var problem: String?

    private var recorder: AVAudioRecorder?
    /// Tapped again while listening: done talking.
    private var endNow = false
    /// Closed or hung up: what was said goes nowhere.
    private var dropped = false

    /// Louder than this counts as talking, in decibels.
    private static let talking: Float = -38
    /// Quiet this long after talking: done.
    private static let pause: TimeInterval = 1.3
    /// Nothing said this long after it opened: nothing to send.
    private static let nobody: TimeInterval = 7
    private static let longest: TimeInterval = 45

    var busy: Bool { state != .idle }

    /// What you said, heard by Flash, or nil: nothing said, stopped, or
    /// it couldn't hear (PROBLEM says why).
    func listen(_ flash: Flash) async -> String? {
        guard state == .idle else { return nil }
        problem = nil
        endNow = false
        dropped = false
        guard await Self.allowed() else {
            problem = "Flash needs the microphone. On the watch: Settings, Privacy & Security, Microphone, Flash."
            WKInterfaceDevice.current().play(.failure)
            return nil
        }
        // Capture the selected output before stopping playback or changing
        // the category, which can temporarily remove it from currentRoute.
        let headset = AVAudioSession.sharedInstance().currentRoute.outputs.first {
            $0.portType == .bluetoothA2DP || $0.portType == .bluetoothHFP
        }
        Speaker.shared.stop()

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("flash-ear.wav")
        try? FileManager.default.removeItem(at: file)
        let settings: [String: Any] = [
            // What Flash's listening model takes: 16 kHz mono 16-bit.
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        do {
            let session = AVAudioSession.sharedInstance()
            // Only opt into a headset microphone for the owner's selected
            // Bluetooth output. If watchOS doesn't offer it, keep recording
            // through the watch instead of failing the whole turn.
            let preferHeadset = Headphones.headsetMicOn && headset != nil
            if #available(watchOS 11.0, *), preferHeadset, let headset {
                do {
                    try session.setCategory(.record, mode: .default, options: .allowBluetooth)
                    try session.setActive(true)
                    // Unlike iOS, watchOS doesn't expose setPreferredInput.
                    // Its actual route is authoritative after activation.
                    let inputs = session.currentRoute.inputs.filter { $0.portType == .bluetoothHFP }
                    guard HeadphoneRoute.matchingInput(inputs.map { ($0.uid, $0.portName) },
                                                       outputID: headset.uid, outputName: headset.portName) != nil else {
                        throw LinkError.refused("The selected headset microphone isn't available.")
                    }
                } catch {
                    try? session.setActive(false)
                    try session.setCategory(.record, mode: .default)
                    try session.setActive(true)
                }
            } else {
                try session.setCategory(.record, mode: .default)
                try session.setActive(true)
            }
            let recorder = try AVAudioRecorder(url: file, settings: settings)
            recorder.isMeteringEnabled = true
            guard recorder.record() else { throw LinkError.refused("The microphone didn't start.") }
            self.recorder = recorder
        } catch {
            finishSession()
            problem = "The microphone didn't start. Try again."
            WKInterfaceDevice.current().play(.failure)
            return nil
        }

        state = .listening
        WKInterfaceDevice.current().play(.start)
        let opened = Date()
        var spoke = false
        var lastLoud = Date()
        while !endNow, !dropped, !Task.isCancelled, let recorder = self.recorder, recorder.isRecording {
            try? await Task.sleep(for: .milliseconds(100))
            recorder.updateMeters()
            let power = recorder.averagePower(forChannel: 0)
            let shown = Double(max(0, min(1, (power + 50) / 45)))
            level = level * 0.5 + shown * 0.5
            if power > Self.talking {
                spoke = true
                lastLoud = Date()
            }
            if spoke, Date().timeIntervalSince(lastLoud) > Self.pause { break }
            if !spoke, Date().timeIntervalSince(opened) > Self.nobody { break }
            if Date().timeIntervalSince(opened) > Self.longest { break }
        }
        recorder?.stop()
        recorder = nil
        level = 0
        finishSession()
        WKInterfaceDevice.current().play(.stop)

        guard !dropped, !Task.isCancelled, spoke || endNow,
              let pcm = Self.samples(in: file), pcm.count > 3_200 else {
            state = .idle
            if !dropped, !spoke { problem = "Didn't hear anything." }
            return nil
        }
        state = .hearing
        defer { state = .idle }
        do {
            let heard = try await flash.hear(pcm)
            let words = heard.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !dropped else { return nil }
            if words.isEmpty {
                problem = "Didn't catch that."
                return nil
            }
            return words
        } catch {
            if !dropped { problem = error.localizedDescription }
            return nil
        }
    }

    /// Done talking: what was said so far is heard.
    func finish() {
        endNow = true
    }

    /// Stops listening, and what was said goes nowhere.
    func drop() {
        dropped = true
        recorder?.stop()
    }

    private func finishSession() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private static func allowed() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        default:
            return await withCheckedContinuation { done in
                AVAudioApplication.requestRecordPermission { done.resume(returning: $0) }
            }
        }
    }

    /// The sound in a WAV file, without its header: the "data" chunk.
    static func samples(in file: URL) -> Data? {
        guard let wav = try? Data(contentsOf: file), wav.count > 12 else { return nil }
        let bytes = [UInt8](wav)
        var at = 12
        while at + 8 <= bytes.count {
            let name = String(bytes: bytes[at..<at + 4], encoding: .ascii) ?? ""
            var size = 0
            for (shift, byte) in bytes[at + 4..<at + 8].enumerated() {
                size |= Int(byte) << (8 * shift)
            }
            let start = at + 8
            if name == "data" {
                let end = min(bytes.count, start + size)
                return start < end ? Data(bytes[start..<end]) : nil
            }
            at = start + size + (size % 2)
        }
        return nil
    }
}

/// The mic that talks to Flash: tap and speak, and it sends itself once
/// you stop. Tapped while it listens, it sends at once. A ring shows how
/// loud it hears you. With PRIMARY, a double tap of your fingers presses
/// it too.
struct TalkButton: View {
    var color: Color = .accentColor
    var size: CGFloat = 44
    var primary = false
    let heard: (String) -> Void
    @EnvironmentObject private var flash: Flash
    @ObservedObject private var ear = Ear.shared

    var body: some View {
        Button {
            press()
        } label: {
            ZStack {
                Circle()
                    .stroke(color.opacity(0.45), lineWidth: 3)
                    .scaleEffect(ear.state == .listening ? 1 + ear.level * 0.35 : 1)
                    .opacity(ear.state == .listening ? 1 : 0)
                    .animation(.easeOut(duration: 0.12), value: ear.level)
                Circle().fill(ear.state == .listening ? Color.red : color)
                if ear.state == .hearing {
                    ProgressView().tint(.black)
                } else {
                    Image(systemName: ear.state == .listening ? "stop.fill" : "waveform")
                        .font(.system(size: size * 0.4, weight: .semibold))
                        .foregroundStyle(.black.opacity(0.8))
                }
            }
            .frame(width: size, height: size)
        }
        .buttonStyle(.plain)
        .disabled(ear.state == .hearing)
        .doubleTapPrimary(primary)
        .accessibilityLabel(ear.state == .listening ? "Done talking" : "Talk")
    }

    private func press() {
        if ear.state == .listening {
            ear.finish()
            return
        }
        Task {
            if let words = await ear.listen(flash) { heard(words) }
        }
    }
}

extension View {
    /// The control a double tap of your fingers presses, on watches that
    /// have it (watchOS 11 and later): one a screen.
    @ViewBuilder
    func doubleTapPrimary(_ on: Bool = true) -> some View {
        if #available(watchOS 11.0, *) {
            handGestureShortcut(.primaryAction, isEnabled: on)
        } else {
            self
        }
    }
}
