import CoreMIDI
import Foundation

/// A MIDI destination as the output menu lists it.
struct MidiPort: Hashable, Identifiable {
    let name: String
    var id: String { name }
}

/// How the output is found: a port by name, or the first port that looks like a target's device.
enum OutputRule: Equatable {
    case named(String)
    case automatic(TargetID)

    /// Port names an automatic rule accepts, best first (lowercased match).
    static func candidates(_ target: TargetID) -> [(String) -> Bool] {
        switch target {
        case .rytm: return [{ $0.contains(MidiNames.rytmMatch) }]
        case .dthing:
            // the Companion translates (Run starts its own clock); else the unit's cable directly, as the Companion
            // itself picks it (MIDI Hub's "D-Thing" port, then a DOREMiDi cable that is not the UMH host)
            return [{ $0 == MidiNames.companionIn.lowercased() }, { $0.hasPrefix("d-thing") },
                    { $0.hasPrefix("doremidi") && !$0.contains("umh") }]
        }
    }
}

/// Which ports are in use right now.
struct MidiStatus: Equatable {
    var padIn = false
    var padOut = false
    /// The pad's output port name, as the Max device's link status shows it.
    var padPort: String?
    /// The output in use (the Rytm or the chosen port); nil = none found.
    var output: String?
    /// Every destination, for the output menu.
    var destinations: [MidiPort] = []

    var padConnected: Bool { padIn && padOut }
}

/// CoreMIDI for AVO BOP: listens to the BopPad, sends to the Rytm (or a chosen output) and talks SysEx with the pad.
/// Ports are found by name and re-found whenever the MIDI setup changes. Callbacks run on CoreMIDI's thread.
/// Sendable by hand: the endpoint state is guarded by `lock`, the callbacks are set once before use.
final class MidiIO: @unchecked Sendable {
    /// A complete channel message from the BopPad.
    var onChannelMessage: (([UInt8]) -> Void)?
    /// The same message with its packet's CoreMIDI host time (the driver's arrival stamp; 0 = none), for measuring.
    var onTimedChannelMessage: (([UInt8], UInt64) -> Void)?
    /// A complete SysEx message (F0 … F7) from the BopPad.
    var onSysex: (([UInt8]) -> Void)?
    /// The ports changed.
    var onStatus: ((MidiStatus) -> Void)?

    private var client = MIDIClientRef()
    private var inPort = MIDIPortRef()
    private var outPort = MIDIPortRef()
    private let lock = NSLock()
    private var padSource: MIDIEndpointRef?
    private var padDestination: MIDIEndpointRef?
    private var output: MIDIEndpointRef?
    private var rule: OutputRule
    private var assembler = SysexAssembler()
    private(set) var status = MidiStatus()

    /// Opens the CoreMIDI client and ports and looks for the devices once.
    /// - Parameter rule: how the output is found
    init(rule: OutputRule) {
        self.rule = rule
        MIDIClientCreateWithBlock(MidiNames.client as CFString, &client) { [weak self] _ in self?.rescan() }
        MIDIInputPortCreateWithProtocol(client, MidiNames.inPort as CFString, ._1_0, &inPort) { [weak self] list, _ in
            self?.received(list)
        }
        MIDIOutputPortCreate(client, MidiNames.outPort as CFString, &outPort)
        rescan()
    }

    /// Changes how the output is found (a preset switch, the OUTPUT menu) and re-scans.
    func setOutput(_ newRule: OutputRule) {
        guard lock.withLock({ rule }) != newRule else { return }
        lock.withLock { rule = newRule }
        rescan()
    }

    /// Re-finds the BopPad and the output among the current endpoints.
    func rescan() {
        let sources = (0..<MIDIGetNumberOfSources()).map(MIDIGetSource)
        let destinations = (0..<MIDIGetNumberOfDestinations()).map(MIDIGetDestination)
        let src = sources.first { MidiIO.name($0).lowercased().contains(MidiNames.padMatch) }
        let padDst = destinations.first { MidiIO.name($0).lowercased().contains(MidiNames.padMatch) }
        lock.lock()
        let out = MidiIO.output(rule, destinations.filter { $0 != padDst })   // never the pad: no loop through it
        if src != padSource {
            if let old = padSource { MIDIPortDisconnectSource(inPort, old) }
            if let new = src { MIDIPortConnectSource(inPort, new, nil) }
            padSource = src
        }
        padDestination = padDst
        output = out
        status = MidiStatus(padIn: src != nil, padOut: padDst != nil, padPort: padDst.map(MidiIO.name), output: out.map(MidiIO.name),
                            destinations: destinations.map { MidiPort(name: MidiIO.name($0)) })
        let current = status
        lock.unlock()
        onStatus?(current)
    }

    /// Sends channel messages (several may be concatenated) to the output. No-op without an output.
    /// - Parameters:
    ///   - bytes: the wire bytes
    ///   - at: when CoreMIDI delivers them (systemUptime seconds); nil = now
    /// - Returns: true when an output took them
    @discardableResult
    func send(_ bytes: [UInt8], at: Double? = nil) -> Bool {
        guard let dest = lock.withLock({ output }) else { return false }
        return MidiIO.sendWords(outPort, dest, UMP.channelWords(bytes), time: at.map(HostClock.hostTime) ?? 0)
    }

    /// Unschedules everything sent with a future time that has not left yet (a released roll's next repeat).
    func flushScheduled() {
        guard let dest = lock.withLock({ output }) else { return }
        MIDIFlushOutput(dest)
    }

    private static func sendWords(_ port: MIDIPortRef, _ dest: MIDIEndpointRef, _ words: [UInt32], time: MIDITimeStamp = 0) -> Bool {
        var words = words
        guard !words.isEmpty else { return false }
        var list = MIDIEventList()
        let packet = MIDIEventListInit(&list, ._1_0)
        _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, packet, time, words.count, &words)
        return MIDISendEventList(port, dest, &list) == noErr
    }

    /// The destination a rule picks among the endpoints.
    private static func output(_ rule: OutputRule, _ destinations: [MIDIEndpointRef]) -> MIDIEndpointRef? {
        switch rule {
        case .named(let name): return destinations.first { MidiIO.name($0) == name }
        case .automatic(let target):
            for accepts in OutputRule.candidates(target) {
                if let d = destinations.first(where: { accepts(MidiIO.name($0).lowercased()) }) { return d }
            }
            return nil
        }
    }

    /// Sends a channel message to the BopPad (Program Change 0–3 selects its stored slots 1–4).
    /// - Returns: false when the pad is not connected
    @discardableResult
    func sendChannelToPad(_ bytes: [UInt8]) -> Bool {
        guard let dest = lock.withLock({ padDestination }) else { return false }
        return MidiIO.sendWords(outPort, dest, UMP.channelWords(bytes))
    }

    /// Sends one SysEx message to the BopPad.
    /// - Returns: false when the pad is not connected
    @discardableResult
    func sendToPad(_ sysex: [UInt8]) -> Bool {
        guard let dest = lock.withLock({ padDestination }) else { return false }
        // MIDISendSysex keeps the request until it completes and advances request.data while sending: the original
        // buffer travels in completionRefCon so the completion frees what was allocated (link/main.swift)
        let data = UnsafeMutablePointer<UInt8>.allocate(capacity: sysex.count)
        data.initialize(from: sysex, count: sysex.count)
        let req = UnsafeMutablePointer<MIDISysexSendRequest>.allocate(capacity: 1)
        req.initialize(to: MIDISysexSendRequest(destination: dest, data: UnsafePointer(data), bytesToSend: UInt32(sysex.count),
                                                 complete: false, reserved: (0, 0, 0), completionProc: { r in
            r.pointee.completionRefCon?.assumingMemoryBound(to: UInt8.self).deallocate()
            r.deallocate()
        }, completionRefCon: UnsafeMutableRawPointer(data)))
        if MIDISendSysex(req) != noErr { data.deallocate(); req.deallocate(); return false }
        return true
    }

    private func received(_ list: UnsafePointer<MIDIEventList>) {
        for packet in list.unsafeSequence() {
            let words = UMP.eventWords(packet)
            var i = 0
            while i < words.count {
                let type = words[i] >> 28, size = UMP.words(forType: type)
                if type == 0x2 {
                    let bytes = UMP.channelBytes(words[i])
                    onChannelMessage?(bytes)
                    onTimedChannelMessage?(bytes, packet.pointee.timeStamp)
                }
                else if type == 0x3, i + 1 < words.count, let m = assembler.feed(words[i], words[i + 1]) { onSysex?(m) }
                i += size
            }
        }
    }

    /// An endpoint's display name ("" when it has none).
    static func name(_ e: MIDIEndpointRef) -> String {
        var name: Unmanaged<CFString>?
        guard MIDIObjectGetStringProperty(e, kMIDIPropertyDisplayName, &name) == noErr, let n = name else { return "" }
        return n.takeRetainedValue() as String
    }
}

/// CoreMIDI names and the substrings that find the devices.
enum MidiNames {
    static let client = "AVO BOP"
    static let inPort = "BopPad in"
    static let outPort = "AVO BOP out"
    static let padMatch = "boppad"
    static let rytmMatch = "rytm"
    /// The virtual input D-Thing Companion (standalone) publishes; it must not start with "D-Thing", or the
    /// Companion's own output search would pick it and loop.
    static let companionIn = "Companion In (D-Thing)"
}
