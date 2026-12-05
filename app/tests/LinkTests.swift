import Foundation

/// The device link's OSC: what the Max device's [udpsend] / [udpreceive] exchange (docs/LINK.md).
enum LinkTests {
    static func run(_ check: Check) {
        // "/hello" with no type tags, as Max sends a bare message
        check.eq(OSC.decode(Array("/hello\0\0".utf8))?.address, "/hello", "bare /hello decodes")

        let status = OSC.encode("/status", [.int(1), .string("BopPad")])
        check.eq(hex(status), "2F 73 74 61 74 75 73 00 2C 69 73 00 00 00 00 01 42 6F 70 50 61 64 00 00",
                 "/status 1 BopPad wire format")
        check.eq(OSC.decode(status)?.ints ?? [], [1], "/status reads back, string skipped")

        // Max may send whole numbers as floats
        let float: [UInt8] = Array("/sysex\0\0,f\0\0".utf8) + [0x43, 0x70, 0x00, 0x00]   // 240.0
        check.eq(OSC.decode(float)?.ints ?? [], [240], "float argument rounds to int")
        check.ok(OSC.decode(Array("/sysex\0\0,i\0\0".utf8) + [0, 0]) == nil, "truncated int rejected")

        // a 522-byte pad dump leaves as 5 datagrams and is joined again
        let dump: [UInt8] = [0xF0] + (0..<520).map { UInt8($0 % 128) } + [0xF7]
        let datagrams = OSC.sysexDatagrams(dump, bytes: 120)
        check.eq(datagrams.count, 5, "522 bytes in 120-byte fragments")
        var joiner = SysexFragments()
        let joined = datagrams.compactMap { OSC.decode($0).flatMap { joiner.feed($0.ints) } }
        check.eq(joined, [dump], "fragments join to the original message")

        var bad = SysexFragments()
        check.ok(bad.feed([0xF0, 0x01, 0x80, 0xF7]) == nil, "data byte >= 0x80 rejected")
        check.ok(bad.feed([0x01, 0xF7]) == nil, "message without F0 rejected")
        check.eq(bad.feed([0xF0, 0x01, 0x33, 0x05, 0xF7]) ?? [], [0xF0, 0x01, 0x33, 0x05, 0xF7], "next F0 starts clean")
    }
}
