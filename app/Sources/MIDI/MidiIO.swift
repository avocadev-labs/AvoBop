import CoreMIDI
import Foundation

/// A MIDI destination as the output menu lists it.
struct MidiPort: Hashable, Identifiable {
    let name: String
    var id: String { name }
}

/// Which ports are in use right now.
struct MidiStatus: Equatable {
    var padIn = false
    var padOut = false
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
    private var chosenOutput: String?
    private var assembler = SysexAssembler()
    private(set) var status = MidiStatus()

    /// Opens the CoreMIDI client and ports and looks for the devices once.
    /// - Parameter chosenOutput: an output port name, nil = the first destination whose name contains "Rytm"
    init(chosenOutput: String?) {
        self.chosenOutput = chosenOutput
        MIDIClientCreateWithBlock(MidiNames.client as CFString, &client) { [weak self] _ in self?.rescan() }
        MIDIInputPortCreateWithProtocol(client, MidiNames.inPort as CFString, ._1_0, &inPort) { [weak self] list, _ in
            self?.received(list)
        }
        MIDIOutputPortCreate(client, MidiNames.outPort as CFString, &outPort)
        rescan()
    }

    /// Chooses the output by name (nil = automatic Rytm) and re-scans.
    func chooseOutput(_ name: String?) {
        lock.withLock { chosenOutput = name }
        rescan()
    }

    /// Re-finds the BopPad and the output among the current endpoints.
    func rescan() {
        let sources = (0..<MIDIGetNumberOfSources()).map(MIDIGetSource)
        let destinations = (0..<MIDIGetNumberOfDestinations()).map(MIDIGetDestination)
        let src = sources.first { MidiIO.name($0).lowercased().contains(MidiNames.padMatch) }
        let padDst = destinations.first { MidiIO.name($0).lowercased().contains(MidiNames.padMatch) }
        lock.lock()
        let chosen = chosenOutput
        let out = destinations.first { d in
            let n = MidiIO.name(d)
            return chosen.map { n == $0 } ?? n.lowercased().contains(MidiNames.rytmMatch)
        }
        if src != padSource {
            if let old = padSource { MIDIPortDisconnectSource(inPort, old) }
            if let new = src { MIDIPortConnectSource(inPort, new, nil) }
            padSource = src
        }
        padDestination = padDst
        output = out
        status = MidiStatus(padIn: src != nil, padOut: padDst != nil, output: out.map(MidiIO.name),
                            destinations: destinations.map { MidiPort(name: MidiIO.name($0)) })
        let current = status
        lock.unlock()
        onStatus?(current)
    }

    /// Sends channel messages (several may be concatenated) to the output. No-op without an output.
    /// - Returns: true when an output took them
    @discardableResult
    func send(_ bytes: [UInt8]) -> Bool {
        guard let dest = lock.withLock({ output }) else { return false }
        var words = UMP.channelWords(bytes)
        guard !words.isEmpty else { return false }
        var list = MIDIEventList()
        let packet = MIDIEventListInit(&list, ._1_0)
        _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, packet, 0, words.count, &words)
        MIDISendEventList(outPort, dest, &list)
        return true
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
                if type == 0x2 { onChannelMessage?(UMP.channelBytes(words[i])) }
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
}
