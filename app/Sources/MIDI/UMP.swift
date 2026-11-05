import CoreMIDI

/// MIDI 1.0 Universal MIDI Packet helpers: reading words in place, SysEx reassembly, MIDI 1.0 channel voice ↔ bytes.
enum UMP {
    /// Message size in 32-bit words by message type (MIDI 2.0 spec table 4).
    static func words(forType type: UInt32) -> Int {
        switch type {
        case 0x0, 0x1, 0x2, 0x6, 0x7: return 1
        case 0x3, 0x4, 0x8, 0x9, 0xA: return 2
        case 0xB, 0xC: return 3
        default: return 4
        }
    }

    /// A packet's words, read in place: CoreMIDI delivers packets longer than the struct's 64-word tuple (a 531-byte
    /// SysEx arrives as 86-word packets), so copying the struct would cut them (link/main.swift).
    static func eventWords(_ packet: UnsafePointer<MIDIEventPacket>) -> [UInt32] {
        guard let offset = MemoryLayout<MIDIEventPacket>.offset(of: \MIDIEventPacket.words) else { return [] }
        let start = UnsafeRawPointer(packet) + offset
        return Array(UnsafeBufferPointer(start: start.assumingMemoryBound(to: UInt32.self), count: Int(packet.pointee.wordCount)))
    }

    /// The bytes of a MIDI 1.0 channel voice word (type 2): 2 bytes for program change / channel pressure, else 3.
    static func channelBytes(_ word: UInt32) -> [UInt8] {
        let status = UInt8((word >> 16) & 0xFF), d1 = UInt8((word >> 8) & 0x7F), d2 = UInt8(word & 0x7F)
        let kind = status & 0xF0
        return kind == 0xC0 || kind == 0xD0 ? [status, d1] : [status, d1, d2]
    }

    /// Splits concatenated channel messages (one cc14 / NRPN value is several) into UMP words. System real-time
    /// bytes (D-Thing Start/Continue/Stop) become one-word system messages (type 1).
    static func channelWords(_ bytes: [UInt8]) -> [UInt32] {
        var words: [UInt32] = []
        var i = 0
        while i < bytes.count {
            let status = bytes[i]
            if status >= 0xF8 { words.append(0x1000_0000 | UInt32(status) << 16); i += 1; continue }
            guard status & 0x80 != 0, status < 0xF0 else { i += 1; continue }
            let length = (status & 0xF0 == 0xC0 || status & 0xF0 == 0xD0) ? 2 : 3
            let d1 = i + 1 < bytes.count ? UInt32(bytes[i + 1] & 0x7F) : 0
            let d2 = length == 3 && i + 2 < bytes.count ? UInt32(bytes[i + 2] & 0x7F) : 0
            words.append(0x2000_0000 | UInt32(status) << 16 | d1 << 8 | d2)
            i += length
        }
        return words
    }
}

/// Collects SysEx bytes from MIDI 1.0 UMP sysex7 packets (message type 3) into whole F0 … F7 messages.
struct SysexAssembler {
    private var bytes: [UInt8] = []

    /// Feeds one two-word sysex7 packet.
    /// - Returns: a complete message when this packet ends one
    mutating func feed(_ word0: UInt32, _ word1: UInt32) -> [UInt8]? {
        guard word0 >> 28 == 0x3 else { return nil }
        let status = (word0 >> 20) & 0xF, count = Int((word0 >> 16) & 0xF)
        let data = [word0 >> 8, word0, word1 >> 24, word1 >> 16, word1 >> 8, word1].prefix(min(count, 6)).map { UInt8($0 & 0x7F) }
        if status == 0 || status == 1 { bytes = [] }
        bytes += data
        guard status == 0 || status == 3 else { return nil }
        defer { bytes = [] }
        return [0xF0] + bytes + [0xF7]
    }
}
