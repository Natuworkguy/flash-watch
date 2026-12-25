import Foundation

/// A local audio route is not a BLE control protocol. AirPods are identified
/// by the system's route name when it identifies them; renamed headsets still
/// get normal Bluetooth audio and volume controls.
enum HeadphoneRoute {
    static func kind(name: String, transport: String) -> String? {
        switch transport {
        case "bluetooth", "bluetooth le":
            return name.range(of: "airpods", options: .caseInsensitive) != nil
                ? "AirPods" : transport
        case "wired":
            return transport
        default:
            return nil
        }
    }

    /// The user's system output volume, not a battery reading nor a writeable
    /// headphone register.
    static func volumePercent(_ value: Float) -> Int? {
        guard value.isFinite, (0...1).contains(value) else { return nil }
        return Int((value * 100).rounded())
    }

    static func matchingInput(_ inputs: [(id: String, name: String)],
                              outputID: String, outputName: String) -> String? {
        // HFP and A2DP may expose different route IDs for the same headset.
        // Don't choose a different device merely because it is nearby.
        inputs.first { $0.id == outputID }?.id
            ?? inputs.first { $0.name.caseInsensitiveCompare(outputName) == .orderedSame }?.id
    }
}
