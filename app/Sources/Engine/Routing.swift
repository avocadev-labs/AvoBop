/// Where a quadrant's messages go: trigger note/channel, destination channel and wire encoding (core.js
/// triggerTarget / scopeChannel / resolveDest / encodeValue).
struct Routing {
    let catalog: ParamCatalog

    /// A resolved modulation destination.
    struct Destination: Equatable {
        let param: Param
        /// 1–16; 0 = channel OFF (nothing is sent).
        let channel: Int
        let encoding: ParamEncoding
        /// The parameter's name, or the loaded machine's label for synth slots.
        let label: String
        let range: ClosedRange<Int>
    }

    /// The channel an instrument's messages for a parameter scope go to; 0 = OFF.
    static func scopeChannel(_ preset: Preset, _ instrument: Int, _ scope: ParamScope) -> Int {
        let g = preset.global
        switch scope {
        case .fx: return g.fxChannel
        case .perf: return g.perfChannel
        case .unit: return g.autoChannel
        case .track: return g.trackChannels[instrument]
        }
    }

    /// The normal trigger note: the quadrant's own, or its instrument's note on the target (Rytm 0–11).
    func normalNote(_ preset: Preset, _ quad: Quadrant) -> Int {
        let notes = TargetInfo.of(preset.target, catalog).notes
        return quad.triggerNote == MappingConstants.autoNote ? notes[quad.instrument] : quad.triggerNote
    }

    /// Outgoing note and channel for quadrant q's trigger (Rytm manual 8.6 / C.8). Channel 0 = OFF.
    func triggerTarget(_ preset: Preset, _ q: Int) -> (channel: Int, note: Int) {
        let quad = preset.quadrants[q], g = preset.global, trackCh = g.trackChannels[min(quad.instrument, 11)]
        if !TargetInfo.of(preset.target, catalog).chromatic { return (g.autoChannel, normalNote(preset, quad)) }
        if quad.triggerMode == .chromatic {
            return (g.chromaticChannel == .auto ? g.autoChannel : trackCh, quad.chromaticNote)
        }
        return (g.normalTriggerChannel == .auto ? g.autoChannel : trackCh, normalNote(preset, quad))
    }

    /// Destination of a slot for quadrant q: parameter, channel, encoding (machine-aware for synth slots).
    /// - Returns: nil when the parameter is unknown
    func destination(_ preset: Preset, _ q: Int, _ slot: ModSlot) -> Destination? {
        guard let p = catalog.byId[slot.dest] else { return nil }
        let instIndex = preset.quadrants[q].instrument
        let machine = preset.instruments[instIndex].machine
        let ch = slot.channel > 0 ? slot.channel : Routing.scopeChannel(preset, instIndex, p.scope)
        var enc = p.encoding, label = p.name, range = p.low...p.high
        if let machines = p.machines, !machine.isEmpty {
            if let m = machines[machine] {
                label = "\(m.label) (\(p.name))"
                if m.fine {
                    enc = ParamEncoding(type: .nrpn14, cc: enc.cc, ccLsb: nil, nrpn: enc.nrpn, step: nil)
                    range = 0...MappingConstants.maxValue14
                }
            } else { label = "\(p.name) (unused on \(machine))" }
        }
        return Destination(param: p, channel: ch, encoding: enc, label: label, range: range)
    }

    /// Wire bytes for one value. cc: 3 bytes; cc14: MSB then LSB CC; nrpn14: CC 99/98/6/38; band: option n as CC n·step.
    /// - Parameters:
    ///   - encoding: the destination's encoding
    ///   - channel: 1–16
    ///   - value: the parameter value
    static func encode(_ encoding: ParamEncoding, channel: Int, value: Int) -> [UInt8] {
        let status = UInt8(0xB0 + channel - 1)
        func b(_ v: Int) -> UInt8 { UInt8(clamping: v) }
        switch encoding.type {
        case .band: return [status, b(encoding.cc), b(clamp(value * (encoding.step ?? 1), 0, 127))]
        case .cc14: return [status, b(encoding.cc), b((value >> 7) & 127), status, b(encoding.ccLsb ?? 0), b(value & 127)]
        case .nrpn14:
            let nrpn = encoding.nrpn ?? [0, 0]
            return [status, 99, b(nrpn[0]), status, 98, b(nrpn[1]), status, 6, b((value >> 7) & 127), status, 38, b(value & 127)]
        case .cc: return [status, b(encoding.cc), b(clamp(value, 0, 127))]
        }
    }
}

func clamp<T: Comparable>(_ v: T, _ lo: T, _ hi: T) -> T { v < lo ? lo : (v > hi ? hi : v) }
