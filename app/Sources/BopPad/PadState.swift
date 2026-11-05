/// What AVO BOP knows of the pad's presets: the edit buffer (what it plays now) and stored slots 1–4, filled from the
/// five dumps that answer a preset request (edit buffer first), as panel.js padDump does.
struct PadState: Equatable {
    private(set) var editBuffer: [Int]?
    private(set) var slots: [[Int]?] = Array(repeating: nil, count: PadSysex.storedSlots)
    private(set) var firmware: String?
    /// Dumps still expected from the last request.
    private(set) var expected = 0

    /// Call when the preset request goes out.
    mutating func requested() { expected = PadSysex.storedSlots + 1 }

    var isReading: Bool { expected > 0 }

    /// The stored slot 1–4 the edit buffer equals (field 0, preset_num, aside); nil = edited or unknown.
    var matchingSlot: Int? {
        guard let edit = editBuffer else { return nil }
        return slots.firstIndex { $0.map { Array($0.dropFirst()) } == Array(edit.dropFirst()) }.map { $0 + 1 }
    }

    /// Takes one SysEx message from the pad.
    /// - Returns: 0 when it was the edit buffer, 1–4 for a stored slot, nil when it was no preset dump
    @discardableResult
    mutating func receive(_ sysex: [UInt8]) -> Int? {
        if let version = PadSysex.firmware(identityReply: sysex) { firmware = version; return nil }
        guard let dump = PadSysex.parseDump(sysex) else { return nil }
        var index = expected > 0 ? PadSysex.storedSlots + 1 - expected : 0   // unrequested dumps are the edit buffer
        if expected > 0 { expected -= 1 }
        // A dropped dump would shift every later slot; stored slots carry their own number in preset_num.
        if index > 0, (1...PadSysex.storedSlots).contains(dump.fields[0]) { index = dump.fields[0] }
        if index == 0 { editBuffer = dump.fields } else { slots[index - 1] = dump.fields }
        return index
    }

    /// Applies live edits to the local copy of the edit buffer.
    mutating func apply(_ changes: [(index: Int, value: Int)]) {
        guard var fields = editBuffer else { return }
        for c in changes { fields[c.index] = c.value }
        editBuffer = fields
    }

    /// One line per quadrant: note(s), channel and modline 1 source, for the probe and the status bar.
    static func summary(_ fields: [Int]) -> [String] {
        (0..<4).map { q in
            let notes = (0..<PadFields.notesPerQuadrant).map { fields[PadFields.note(q, $0)] }.filter { $0 >= 0 }
            let ch = fields[PadFields.quad(q, .channel)] + 1
            let source = PadFields.modSource(fields, q, 0)
            let extra = (1..<PadFields.modlines).compactMap { m -> String? in
                let type = PadFields.modType(fields, q, m), src = PadFields.modSource(fields, q, m).source
                guard type.type != "off" else { return nil }
                return "\(src.rawValue)→\(type.type == "cc" ? "CC\(type.cc)" : type.type)"
            }
            let noteText = notes.isEmpty ? "none" : notes.map(String.init).joined(separator: ",")
            return "\(MappingConstants.quadrantLetters[q])  note \(noteText)  ch\(ch)  modline1 \(source.source.rawValue)"
                + (source.invert ? " (inverted)" : "") + (extra.isEmpty ? "" : "  " + extra.joined(separator: " "))
        }
    }
}

extension PadSysex {
    /// The firmware version of a universal identity reply (19 bytes, version in bytes 15–17).
    static func firmware(identityReply bytes: [UInt8]) -> String? {
        guard bytes.count == 19, bytes[0] == 0xF0, bytes[1] == 0x7E, bytes[3] == 0x06, bytes[4] == 0x02 else { return nil }
        return "\(bytes[15]).\(bytes[16]).\(bytes[17])"
    }
}
