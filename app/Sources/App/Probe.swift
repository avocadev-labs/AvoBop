import Foundation

/// `AVO BOP --probe`: a headless check against the real pad. Opens CoreMIDI, finds the BopPad, asks for its presets
/// and prints each quadrant's note / channel / modline-1 source from the edit buffer, then the output status.
enum Probe {
    /// - Returns: the exit status (0 = the pad answered with its edit buffer)
    static func run() -> Int32 {
        let io = MidiIO(chosenOutput: UserDefaults.standard.string(forKey: AppConstants.DefaultsKey.output))
        let lock = NSLock()
        var pad = PadState()
        io.onSysex = { bytes in lock.withLock { _ = pad.receive(bytes) } }
        let status = io.status
        print("AVO BOP probe")
        print("BopPad in:  \(status.padIn ? "found" : "NOT FOUND")   out: \(status.padOut ? "found" : "NOT FOUND")")
        print("Output:     \(status.output ?? "none (no port named Rytm)")")
        print("Ports:      \(status.destinations.map(\.name).joined(separator: ", "))")
        guard status.padConnected else { print("FAIL the BopPad is not connected"); return 1 }

        lock.withLock { pad.requested() }
        io.sendToPad(PadSysex.identityRequest)
        io.sendToPad(PadSysex.requestPresets())
        let deadline = Date().addingTimeInterval(AppConstants.Timing.probeTimeoutSeconds)
        while Date() < deadline && lock.withLock({ pad.isReading || pad.firmware == nil }) {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        let result = lock.withLock { pad }
        print("Firmware:   \(result.firmware ?? "no identity reply")")
        guard let edit = result.editBuffer else { print("FAIL no preset dump within \(Int(AppConstants.Timing.probeTimeoutSeconds)) s"); return 1 }
        let name = PadFields.name(edit)
        print("Edit buffer\(name.isEmpty ? "" : " \"\(name)\""):")
        for line in PadState.summary(edit) { print("  " + line) }
        for (i, slot) in result.slots.enumerated() {
            guard let slot else { print("Slot \(i + 1): not received"); continue }
            let notes = (0..<4).map { "\(MappingConstants.quadrantLetters[$0])=\(slot[PadFields.note($0, 0)])" }.joined(separator: " ")
            print("Slot \(i + 1): \(PadFields.name(slot).isEmpty ? "(no name)" : PadFields.name(slot))  \(notes)")
        }
        let input = PadFields.toInput(edit)
        print("AVO BOP reads: channels \(input.channels.map(String.init).joined(separator: "/"))  note filters " +
              input.notes.map(String.init).joined(separator: "/"))
        return 0
    }
}
