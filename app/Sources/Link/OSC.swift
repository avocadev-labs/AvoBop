import Foundation

/// The OSC subset the AVO BOP device's [udpsend] / [udpreceive] use: int32 and string arguments (docs/LINK.md).
/// Same encoding as link/main.swift, which stays a single-file tool.
enum OSC {
    enum Arg: Equatable { case int(Int32), string(String) }

    /// Encodes one OSC message.
    /// - Parameters:
    ///   - address: OSC address ("/sysex")
    ///   - args: int32 / string arguments
    /// - Returns: the datagram
    static func encode(_ address: String, _ args: [Arg]) -> [UInt8] {
        var tags = ","
        var body: [UInt8] = []
        for a in args {
            switch a {
            case .int(let v): tags += "i"; body += int(v)
            case .string(let s): tags += "s"; body += string(s)
            }
        }
        return string(address) + string(tags) + body
    }

    /// Decodes one OSC message; floats become ints (Max sends whole numbers as either), strings are skipped.
    /// - Parameter d: the datagram
    /// - Returns: address and int arguments, nil for anything malformed
    static func decode(_ d: [UInt8]) -> (address: String, ints: [Int])? {
        func readString(_ at: inout Int) -> String? {
            guard at < d.count, let end = d[at...].firstIndex(of: 0) else { return nil }
            let s = String(decoding: d[at..<end], as: UTF8.self)
            at += padded(end - at)
            return s
        }
        func readWord(_ at: inout Int) -> UInt32? {
            guard at + 4 <= d.count else { return nil }
            let w = UInt32(d[at]) << 24 | UInt32(d[at + 1]) << 16 | UInt32(d[at + 2]) << 8 | UInt32(d[at + 3])
            at += 4
            return w
        }
        var at = 0
        guard let address = readString(&at), address.hasPrefix("/") else { return nil }
        guard at < d.count else { return (address, []) }
        guard let tags = readString(&at), tags.hasPrefix(",") else { return nil }
        var ints: [Int] = []
        for t in tags.dropFirst() {
            switch t {
            case "i": guard let w = readWord(&at) else { return nil }; ints.append(Int(Int32(bitPattern: w)))
            case "f": guard let w = readWord(&at) else { return nil }; ints.append(Int(Float(bitPattern: w).rounded()))
            case "s": guard readString(&at) != nil else { return nil }
            default: return nil
            }
        }
        return (address, ints)
    }

    /// Splits a SysEx message into /sysex datagrams of at most `bytes` data bytes each.
    static func sysexDatagrams(_ message: [UInt8], bytes: Int) -> [[UInt8]] {
        stride(from: 0, to: message.count, by: bytes).map { start in
            encode("/sysex", message[start..<min(start + bytes, message.count)].map { .int(Int32($0)) })
        }
    }

    /// Pads a byte count to the next multiple of four, as OSC requires (a string always gets at least one 0).
    private static func padded(_ n: Int) -> Int { (n + 4) & ~3 }

    private static func string(_ s: String) -> [UInt8] {
        var b = Array(s.utf8)
        b += [UInt8](repeating: 0, count: padded(b.count) - b.count)
        return b
    }

    private static func int(_ v: Int32) -> [UInt8] {
        let u = UInt32(bitPattern: v)
        return [UInt8(u >> 24), UInt8((u >> 16) & 0xFF), UInt8((u >> 8) & 0xFF), UInt8(u & 0xFF)]
    }
}

/// Joins the device's /sysex fragments back into whole messages: a message starts at F0 and is complete at F7.
struct SysexFragments {
    private var pending: [UInt8] = []

    /// Adds one fragment.
    /// - Parameter ints: the fragment's arguments
    /// - Returns: a complete, well-formed F0 … F7 message once its last fragment arrives
    mutating func feed(_ ints: [Int]) -> [UInt8]? {
        let bytes = ints.map { UInt8(clamping: $0) }
        if bytes.first == 0xF0 { pending = [] }
        pending += bytes
        guard pending.last == 0xF7 else { return nil }
        defer { pending = [] }
        guard pending.first == 0xF0, pending.dropFirst().dropLast().allSatisfy({ $0 < 0x80 }) else { return nil }
        return pending
    }
}
