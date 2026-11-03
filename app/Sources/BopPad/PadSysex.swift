/// The BopPad Editor's SysEx (docs/BOPPAD_PROTOCOL.md, m4l/js/boppad.js): 7-in-8 packing, full preset, live edit,
/// preset request, dump parsing.
enum PadSysex {
    static let header: [UInt8] = [0xF0, 0x00, 0x01, 0x5F, 0x7A, 0x75, 0x00]
    static let fieldCount = 448
    static let dumpLength = 522        // a preset reply from firmware 3.x: F0 + 65 packed groups + F7
    static let storedSlots = 4         // stored presets 1–4; 0 = the edit buffer
    static let payloadMarker: UInt8 = 0xA1
    static let identityRequest: [UInt8] = [0xF0, 0x7E, 0x7F, 0x06, 0x01, 0xF7]

    /// Packs bytes 7 at a time: seven low-7-bit bytes, then one byte whose bit k is the top bit of byte k.
    /// A partial last group is padded with zeros.
    static func pack(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        for i in stride(from: 0, to: bytes.count, by: 7) {
            var msb: UInt8 = 0
            for k in 0..<7 {
                let b = i + k < bytes.count ? bytes[i + k] : 0
                out.append(b & 0x7F)
                if b & 0x80 != 0 { msb |= 1 << k }
            }
            out.append(msb)
        }
        return out
    }

    /// Inverse of `pack`; a trailing partial group is ignored.
    static func unpack(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        var i = 0
        while i + 8 <= bytes.count {
            for k in 0..<7 { out.append((bytes[i + k] & 0x7F) | ((bytes[i + 7] >> k) & 1 == 1 ? 0x80 : 0)) }
            i += 8
        }
        return out
    }

    private static func frame(_ cmd: UInt8, _ sub: UInt8, _ payload: [UInt8]) -> [UInt8] {
        header + [0x01, cmd, sub] + pack([payloadMarker] + payload) + [0xF7]
    }

    /// Asks for every preset: the pad answers with five dumps, the edit buffer first, then slots 1–4.
    static func requestPresets() -> [UInt8] { header + [0x01, 0x33, 0x05, 0xF7] }

    /// A whole preset (531 bytes). Slot 0 loads it into the edit buffer (heard at once, not stored); 1–4 store it.
    /// - Parameters:
    ///   - fields: 448 signed fields
    ///   - slot: 0–4, written into preset_num
    static func presetMessage(_ fields: [Int], slot: Int) -> [UInt8] {
        var body = Array(fields.prefix(fieldCount)).map { UInt8(truncatingIfNeeded: $0) }
        body[0] = UInt8(slot)
        let sum = body.reduce(UInt8(0)) { $0 &+ $1 }
        return frame(0x22, 0x20, [UInt8(fieldCount >> 8), UInt8(fieldCount & 0xFF)] + body + [sum])
    }

    /// One field of the edit buffer, applied by the pad at once (the editor's live edit, 19 bytes).
    static func editMessage(index: Int, value: Int) -> [UInt8] {
        frame(0x22, 0x21, [0x01, UInt8(index >> 8), UInt8(index & 0xFF), UInt8(truncatingIfNeeded: value)])
    }

    /// Reads a preset dump (replies carry no maker header: everything after F0 is packed).
    /// - Parameter bytes: one complete SysEx message
    /// - Returns: the slot (0 = edit buffer) and 448 fields; nil when it is not a firmware 3.x preset dump
    static func parseDump(_ bytes: [UInt8]) -> (slot: Int, fields: [Int])? {
        guard bytes.count == dumpLength, bytes.first == 0xF0, bytes.last == 0xF7 else { return nil }
        let raw = unpack(Array(bytes[1..<(bytes.count - 1)]))
        guard raw.count >= fieldCount + 2 else { return nil }
        let fields = (0..<fieldCount).map { PadFields.signed($0, raw[$0 + 2]) }
        guard (0...storedSlots).contains(fields[0]) else { return nil }
        return (fields[0], fields)
    }

    /// A dump as the pad sends it (F0, packed [count, 448 fields, checksum], F7): used by tests and the snapshot demo.
    static func dump(_ fields: [Int]) -> [UInt8] {
        let raw = [UInt8(0x01), 0xC0] + fields.map { UInt8(truncatingIfNeeded: $0) } + [0]
        return [0xF0] + pack(raw) + [0xF7]
    }
}
