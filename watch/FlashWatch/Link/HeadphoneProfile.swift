import Foundation

// How the app reaches the controls of headphones that speak a known
// protocol over Bluetooth LE. The app knows no headphones of its own: Flash
// hands it profiles (data), and this follows them. Foundation only, so the
// phone and the watch share it as it is.

struct HeadphoneProfile: Equatable {
    struct Read: Equatable {
        var send: String
        var ok: [Int]
        var at: Int
        var mask: Int?
        var signed: Bool
        var max: Int?
    }

    struct Write: Equatable {
        var send: String
        var ok: [Int]
        var readAfter: Bool
    }

    struct Choice: Equatable {
        var value: Int
        var label: String
    }

    struct MoreChoices: Equatable {
        var from: Int
        var to: Int
        var send: String
        var ok: [Int]
        var name: (Int, Int)
        var validAt: Int
        var named: [Int]

        static func == (a: MoreChoices, b: MoreChoices) -> Bool {
            a.from == b.from && a.to == b.to && a.send == b.send && a.ok == b.ok
                && a.name == b.name && a.validAt == b.validAt && a.named == b.named
        }
    }

    struct Control: Equatable {
        var id: String
        var label: String
        var kind: String          // choice, toggle, level, info
        var read: Read
        var write: Write?
        var choices: [Choice]
        var more: MoreChoices?
        var min: Int
        var max: Int
        var battery: Bool
    }

    var id: String
    var label: String
    var services: [String]
    var service: String
    var characteristics: [String]
    var segment: Int
    var probe: Read?
    var spacing: TimeInterval
    var key: Int
    var opAt: Int?
    var opMask: Int
    var lengthAt: Int?
    var header: Int?
    var errors: [Int]
    var controls: [Control]

    init?(_ json: JSON) {
        id = json["id"].string
        label = json["label"].string
        services = json["match"]["services"].array.map { $0.string.uppercased() }
        let link = json["link"]
        service = link["service"].string.uppercased()
        characteristics = link["characteristics"].array.map { $0.string.uppercased() }
        segment = link["segment"].int
        spacing = Double(link["spacing_ms"].int) / 1000
        if case .dict = link["probe"] {
            probe = Read(send: link["probe"]["send"].string, ok: link["probe"]["ok"].array.map(\.int),
                         at: 0, mask: nil, signed: false, max: nil)
        }
        let frame = json["frame"]
        key = frame["key"].int
        if case .num = frame["header"] {
            header = frame["header"].int
            opAt = frame["op_at"].int
            lengthAt = frame["length_at"].int
        }
        opMask = frame["op_mask"].int == 0 ? 255 : frame["op_mask"].int
        errors = json["errors"].array.map(\.int)
        controls = json["controls"].array.compactMap(Self.control)
        guard !id.isEmpty, !service.isEmpty, !characteristics.isEmpty, !controls.isEmpty else { return nil }
    }

    private static func read(_ json: JSON) -> Read {
        Read(send: json["send"].string, ok: json["ok"].array.map(\.int), at: json["at"].int,
             mask: json["mask"].int == 0 ? nil : json["mask"].int, signed: json["signed"].bool,
             max: json["max"].int == 0 ? nil : json["max"].int)
    }

    private static func control(_ json: JSON) -> Control? {
        let id = json["id"].string, kind = json["kind"].string
        guard !id.isEmpty, ["choice", "toggle", "level", "info"].contains(kind),
              !json["read"]["send"].string.isEmpty else { return nil }
        var write: Write?
        if !json["write"]["send"].string.isEmpty {
            write = Write(send: json["write"]["send"].string, ok: json["write"]["ok"].array.map(\.int),
                          readAfter: json["write"]["read_after"].bool)
        }
        var more: MoreChoices?
        let m = json["more_choices"]
        if !m["send"].string.isEmpty, m["name"].array.count == 2 {
            more = MoreChoices(from: m["from"].int, to: m["to"].int, send: m["send"].string,
                               ok: m["ok"].array.map(\.int),
                               name: (m["name"].array[0].int, m["name"].array[1].int),
                               validAt: m["valid_at"].int, named: m["named"].array.map(\.int))
        }
        return Control(id: id, label: json["label"].string.isEmpty ? id : json["label"].string,
                       kind: kind, read: read(json["read"]), write: write,
                       choices: json["choices"].array.map { Choice(value: $0["value"].int, label: $0["label"].string) },
                       more: more, min: json["min"].int, max: json["max"].int,
                       battery: json["battery"].bool)
    }

    // Packets --------------------------------------------------------------

    enum Problem: Error, Equatable {
        case badBytes, refused, noAnswer, tooLong, outOfOrder
    }

    /// SEND's hex as bytes, with {v} (VALUE as one byte, two's complement
    /// when below zero) and {n} (a slot) filled in.
    static func bytes(_ send: String, v: Int = 0, n: Int = 0) throws -> Data {
        let filled = send
            .replacingOccurrences(of: "{v}", with: String(format: "%02X", UInt8(truncatingIfNeeded: v)))
            .replacingOccurrences(of: "{n}", with: String(format: "%02X", UInt8(truncatingIfNeeded: n)))
            .replacingOccurrences(of: " ", with: "")
        guard filled.count % 2 == 0 else { throw Problem.badBytes }
        var out = Data()
        var index = filled.startIndex
        while index < filled.endIndex {
            let next = filled.index(index, offsetBy: 2)
            guard let byte = UInt8(filled[index..<next], radix: 16) else { throw Problem.badBytes }
            out.append(byte)
            index = next
        }
        return out
    }

    /// The pieces DATA goes out in: each after a byte that says which piece
    /// of how many (high half: the last index, low half: this one).
    func pieces(_ data: Data) throws -> [Data] {
        guard segment > 0 else { return [data] }
        let count = (data.count + segment - 1) / segment
        guard count >= 1, count <= 16 else { throw Problem.tooLong }
        return (0..<count).map { i in
            Data([UInt8(((count - 1) << 4) | i)]) + data.dropFirst(i * segment).prefix(segment)
        }
    }

    /// What came back for ASKED, among the packets in REPLY: the payload,
    /// Problem.refused when the headphones said no, nil when none of these
    /// packets is its answer.
    func answer(to asked: Data, ok: [Int], in reply: Data) throws -> Data? {
        let asked = [UInt8](asked), bytes = [UInt8](reply)
        guard let header, let opAt, let lengthAt else {
            // Matched by its leading bytes alone; the rest is the payload.
            guard bytes.count >= key, Array(bytes.prefix(key)) == Array(asked.prefix(key)) else { return nil }
            return Data(bytes.dropFirst(key))
        }
        var at = 0
        while at + header <= bytes.count {
            let length = Int(bytes[at + lengthAt])
            let end = at + header + length
            guard end <= bytes.count else { return nil }
            let packet = Array(bytes[at..<end])
            if Array(packet.prefix(key)) == Array(asked.prefix(key)) {
                let op = Int(packet[opAt]) & opMask
                if errors.contains(op) { throw Problem.refused }
                if ok.contains(op) { return Data(packet.dropFirst(header)) }
            }
            at = end
        }
        return nil
    }

    /// The control's value in PAYLOAD.
    static func value(_ read: Read, _ payload: Data) -> Int? {
        let bytes = [UInt8](payload)
        guard read.at < bytes.count else { return nil }
        var found = read.signed ? Int(Int8(bitPattern: bytes[read.at])) : Int(bytes[read.at])
        if let mask = read.mask { found &= mask }
        if let top = read.max, found > top { return nil }
        return found
    }

    /// A slot's name in PAYLOAD (more_choices), or nil for an empty one.
    static func slotName(_ more: MoreChoices, slot: Int, _ payload: Data) -> String? {
        let bytes = [UInt8](payload)
        guard more.name.1 <= bytes.count, more.name.0 < more.name.1 else { return nil }
        let raw = bytes[more.name.0..<more.name.1].prefix { $0 != 0 }
        guard let name = String(bytes: raw, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, name != "None" else { return nil }
        let valid = more.validAt < bytes.count && bytes[more.validAt] != 0
        return valid || more.named.contains(slot) ? name : nil
    }
}

/// Puts the pieces of one answer back together.
struct HeadphonePieces {
    private var last: Int?
    private var next = 0
    private var buffer = Data()

    mutating func take(_ piece: Data, segmented: Bool) throws -> Data? {
        guard segmented else { return piece }
        guard let head = piece.first else { reset(); throw HeadphoneProfile.Problem.outOfOrder }
        let top = Int(head >> 4), index = Int(head & 0x0F)
        if index == 0 { reset(); last = top }
        guard let last, index == next, top == last else { reset(); throw HeadphoneProfile.Problem.outOfOrder }
        guard buffer.count + piece.count <= 4096 else { reset(); throw HeadphoneProfile.Problem.tooLong }
        buffer.append(piece.dropFirst())
        next += 1
        if index == top {
            let whole = buffer
            reset()
            return whole
        }
        return nil
    }

    mutating func reset() {
        last = nil
        next = 0
        buffer = Data()
    }
}
