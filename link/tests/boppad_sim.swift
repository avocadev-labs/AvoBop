// boppad_sim — a stand-in BopPad for the link's end-to-end test (link/tests/e2e.sh). It publishes virtual CoreMIDI
// endpoints named "BopPad Sim", prints the length of every SysEx message it receives ("got <n>"), and answers the
// read-presets request with the dumps in the file given as its argument (one message per line, decimal bytes).
// Replies go out as legacy byte packets, as from a USB device, so CoreMIDI's UMP translation reaches the link.
import CoreMIDI
import Foundation

let request: [UInt8] = [0xF0, 0x00, 0x01, 0x5F, 0x7A, 0x75, 0x00, 0x01, 0x33, 0x05, 0xF7]

@main
struct Sim {
    static var legacySource = MIDIEndpointRef()
    static var dumps: [[UInt8]] = []
    static var incoming: [UInt8] = []

    /** Each dump as one legacy byte packet, the way a USB MIDI 1.0 driver hands SysEx to CoreMIDI; CoreMIDI translates
     *  it to UMP for the link's protocol-1.0 port (that translation produces packets longer than 64 words). */
    static func reply() {
        let size = 8192
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { raw.deallocate() }
        let list = raw.bindMemory(to: MIDIPacketList.self, capacity: 1)
        for d in dumps {
            let packet = MIDIPacketListInit(list)
            _ = MIDIPacketListAdd(list, size, packet, 0, d.count, d)
            MIDIReceived(legacySource, list)
        }
    }

    static func main() {
        dumps = (try? String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8))?
            .split(separator: "\n").map { $0.split(separator: " ").compactMap { UInt8($0) } } ?? []
        var client = MIDIClientRef(), dest = MIDIEndpointRef()
        MIDIClientCreateWithBlock("BopPad Sim" as CFString, &client, nil)
        MIDISourceCreate(client, "BopPad Sim" as CFString, &legacySource)
        // the legacy byte-stream destination: what a USB device receives, independent of UMP translation
        MIDIDestinationCreateWithBlock(client, "BopPad Sim" as CFString, &dest) { list, _ in
            for packet in list.unsafeSequence() {
                // read in place: packets can be longer than MIDIPacket's 256-byte data tuple
                let start = UnsafeRawPointer(packet) + MemoryLayout<MIDIPacket>.offset(of: \MIDIPacket.data)!
                let bytes = Array(UnsafeBufferPointer(start: start.assumingMemoryBound(to: UInt8.self), count: Int(packet.pointee.length)))
                for b in bytes {
                    if b == 0xF0 { incoming = [] }
                    incoming.append(b)
                    if b == 0xF7 {
                        print("got \(incoming.count)")
                        fflush(stdout)
                        if incoming == request { DispatchQueue.main.async { reply() } }
                    }
                }
            }
        }
        print("ready")
        fflush(stdout)
        RunLoop.main.run()
    }
}
