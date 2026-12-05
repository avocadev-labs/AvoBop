// AVO BOP Link — relays SysEx between the AVO BOP Max for Live device and the BopPad. Live filters SysEx on its own
// MIDI ports (docs/RESEARCH.md §3), so this helper opens the BopPad's CoreMIDI endpoints itself and talks to the device
// over OSC on localhost (docs/LINK.md):
// SysEx travels in /sysex fragments of at most 120 bytes (small UDP packets for Max); a message starts at F0 and is
// complete at F7.
//   device -> link  127.0.0.1:47480   /sysex <int …>   bytes for the BopPad (fragments of F0 … F7)
//                                     /hello           ask for a status reply now
//   link -> device  127.0.0.1:47481   /sysex <int …>   a SysEx message from the BopPad (its replies have no maker ID)
//                                     /status <int connected> <string port>   every second and after /hello
// Notes and CCs are left to Live: the link only forwards SysEx.
import CoreMIDI
import Foundation

let listenPort: UInt16 = 47480
let replyPort: UInt16 = 47481
let portMatch = "boppad"
let rescanSeconds = 2.0
let statusSeconds = 1.0
let fragmentBytes = 120

// MARK: - OSC (the subset Max's [udpsend] / [udpreceive] use: int32 and string arguments)

/** Pads a byte count to the next multiple of four, as OSC requires. */
func oscPadded(_ n: Int) -> Int { (n + 4) & ~3 }

func oscString(_ s: String) -> [UInt8] {
    var b = Array(s.utf8)
    b += [UInt8](repeating: 0, count: oscPadded(b.count) - b.count)
    return b
}

func oscInt(_ v: Int32) -> [UInt8] {
    let u = UInt32(bitPattern: v)
    return [UInt8(u >> 24), UInt8((u >> 16) & 0xFF), UInt8((u >> 8) & 0xFF), UInt8(u & 0xFF)]
}

enum OscArg { case int(Int32), string(String) }

/** Encodes one OSC message.
 *  - address: OSC address ("/sysex")
 *  - args: int32 / string arguments
 *  - returns: the datagram */
func oscEncode(_ address: String, _ args: [OscArg]) -> [UInt8] {
    var tags = ","
    var body: [UInt8] = []
    for a in args {
        switch a {
        case .int(let v): tags += "i"; body += oscInt(v)
        case .string(let s): tags += "s"; body += oscString(s)
        }
    }
    return oscString(address) + oscString(tags) + body
}

/** Decodes one OSC message; floats become ints (Max sends whole numbers as either). Nil for anything malformed. */
func oscDecode(_ d: [UInt8]) -> (String, [Int])? {
    func readString(_ at: inout Int) -> String? {
        guard let end = d[at...].firstIndex(of: 0) else { return nil }
        let s = String(decoding: d[at..<end], as: UTF8.self)
        at += oscPadded(end - at)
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

// MARK: - UDP

final class Udp {
    private let fd: Int32
    private var reply = sockaddr_in()

    init?(listen: UInt16, reply replyTo: UInt16) {
        fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return nil }
        var addr = Udp.loopback(listen)
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard ok == 0 else { close(fd); return nil }
        reply = Udp.loopback(replyTo)
    }

    static func loopback(_ port: UInt16) -> sockaddr_in {
        var a = sockaddr_in()
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        return a
    }

    func send(_ bytes: [UInt8]) {
        var to = reply
        _ = bytes.withUnsafeBytes { buf in
            withUnsafePointer(to: &to) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, buf.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    /** Reads datagrams forever on a background thread. */
    func receive(_ handle: @escaping ([UInt8]) -> Void) {
        Thread.detachNewThread { [fd] in
            var buf = [UInt8](repeating: 0, count: 65536)
            while true {
                let n = recv(fd, &buf, buf.count, 0)
                if n > 0 { handle(Array(buf[0..<n])) }
            }
        }
    }
}

// MARK: - CoreMIDI

func endpointName(_ e: MIDIEndpointRef) -> String {
    var name: Unmanaged<CFString>?
    guard MIDIObjectGetStringProperty(e, kMIDIPropertyDisplayName, &name) == noErr, let n = name else { return "" }
    return n.takeRetainedValue() as String
}

func findEndpoint(count: Int, get: (Int) -> MIDIEndpointRef) -> MIDIEndpointRef? {
    (0..<count).map(get).first { endpointName($0).lowercased().contains(portMatch) }
}

/** Collects SysEx bytes from MIDI 1.0 UMP sysex7 packets (message type 3) into whole F0 … F7 messages. */
struct SysexAssembler {
    private var bytes: [UInt8] = []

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

final class Link {
    private var client = MIDIClientRef()
    private var inPort = MIDIPortRef()
    private var outPort = MIDIPortRef()
    private var source: MIDIEndpointRef?
    private var destination: MIDIEndpointRef?
    private var assembler = SysexAssembler()
    private let udp: Udp
    private let queue = DispatchQueue(label: "avobop.link")

    init(udp: Udp) {
        self.udp = udp
        MIDIClientCreateWithBlock("AVO BOP Link" as CFString, &client) { [weak self] _ in self?.queue.async { self?.rescan() } }
        MIDIInputPortCreateWithProtocol(client, "BopPad in" as CFString, ._1_0, &inPort) { [weak self] list, _ in
            self?.received(list)
        }
        MIDIOutputPortCreate(client, "BopPad out" as CFString, &outPort)
    }

    func start() {
        udp.receive { [weak self] d in self?.queue.async { self?.command(d) } }
        queue.async { self.rescan() }
        let rescan = DispatchSource.makeTimerSource(queue: queue)
        rescan.schedule(deadline: .now() + rescanSeconds, repeating: rescanSeconds)
        rescan.setEventHandler { [weak self] in self?.rescan() }
        rescan.resume()
        let status = DispatchSource.makeTimerSource(queue: queue)
        status.schedule(deadline: .now(), repeating: statusSeconds)
        status.setEventHandler { [weak self] in self?.sendStatus() }
        status.resume()
        timers = [rescan, status]
    }
    private var timers: [DispatchSourceTimer] = []

    private func rescan() {
        let src = findEndpoint(count: MIDIGetNumberOfSources(), get: MIDIGetSource)
        if src != source {
            if let old = source { MIDIPortDisconnectSource(inPort, old) }
            if let new = src { MIDIPortConnectSource(inPort, new, nil) }
            source = src
            sendStatus()
        }
        destination = findEndpoint(count: MIDIGetNumberOfDestinations(), get: MIDIGetDestination)
    }

    private func sendStatus() {
        let name = destination.map(endpointName) ?? ""
        udp.send(oscEncode("/status", [.int(source != nil && destination != nil ? 1 : 0), .string(name)]))
    }

    private func command(_ datagram: [UInt8]) {
        guard let (address, ints) = oscDecode(datagram) else { return }
        if address == "/hello" { sendStatus(); return }
        guard address == "/sysex" else { return }
        let bytes = ints.map { UInt8(clamping: $0) }
        if bytes.first == 0xF0 { pending = [] }
        pending += bytes
        guard pending.last == 0xF7 else { return }
        let message = pending
        pending = []
        guard message.first == 0xF0, message.dropFirst().dropLast().allSatisfy({ $0 < 0x80 }), let dest = destination else { return }
        sendSysex(message, to: dest)
    }
    private var pending: [UInt8] = []

    private func sendSysex(_ bytes: [UInt8], to dest: MIDIEndpointRef) {
        // MIDISendSysex keeps the request until it completes and advances request.data while sending: the original
        // buffer travels in completionRefCon so the completion frees what was allocated
        let data = UnsafeMutablePointer<UInt8>.allocate(capacity: bytes.count)
        data.initialize(from: bytes, count: bytes.count)
        let req = UnsafeMutablePointer<MIDISysexSendRequest>.allocate(capacity: 1)
        req.initialize(to: MIDISysexSendRequest(destination: dest, data: UnsafePointer(data), bytesToSend: UInt32(bytes.count),
                                                 complete: false, reserved: (0, 0, 0), completionProc: { r in
            r.pointee.completionRefCon?.assumingMemoryBound(to: UInt8.self).deallocate()
            r.deallocate()
        }, completionRefCon: UnsafeMutableRawPointer(data)))
        if MIDISendSysex(req) != noErr { data.deallocate(); req.deallocate() }
    }

    private func received(_ list: UnsafePointer<MIDIEventList>) {
        var messages: [[UInt8]] = []
        for packet in list.unsafeSequence() {
            let words = eventWords(packet)
            var i = 0
            while i < words.count {
                let size = umpWords(words[i] >> 28)
                if size == 2, i + 1 < words.count, let m = assembler.feed(words[i], words[i + 1]) { messages.append(m) }
                i += size
            }
        }
        for m in messages {
            for start in stride(from: 0, to: m.count, by: fragmentBytes) {
                udp.send(oscEncode("/sysex", m[start..<min(start + fragmentBytes, m.count)].map { .int(Int32($0)) }))
            }
        }
    }
}

/** UMP message size in 32-bit words by message type (MIDI 2.0 spec table 4). */
func umpWords(_ type: UInt32) -> Int {
    switch type {
    case 0x0, 0x1, 0x2, 0x6, 0x7: return 1
    case 0x3, 0x4, 0x8, 0x9, 0xA: return 2
    case 0xB, 0xC: return 3
    default: return 4
    }
}

/** A packet's words, read in place: CoreMIDI delivers packets longer than the struct's 64-word tuple (a 531-byte
 *  SysEx arrives as 86-word packets), so copying the struct would cut them. */
func eventWords(_ packet: UnsafePointer<MIDIEventPacket>) -> [UInt32] {
    let start = UnsafeRawPointer(packet) + MemoryLayout<MIDIEventPacket>.offset(of: \MIDIEventPacket.words)!
    return Array(UnsafeBufferPointer(start: start.assumingMemoryBound(to: UInt32.self), count: Int(packet.pointee.wordCount)))
}

// MARK: - main

@main
struct Main {
    static func main() {
        guard let udp = Udp(listen: listenPort, reply: replyPort) else {
            FileHandle.standardError.write("AVO BOP Link: UDP port \(listenPort) is taken (another link running?)\n".data(using: .utf8)!)
            exit(1)
        }
        let link = Link(udp: udp)
        link.start()
        withExtendedLifetime(link) { RunLoop.main.run() }
    }
}
