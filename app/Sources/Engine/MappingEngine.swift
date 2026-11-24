import Foundation

/// The live value of every source of one quadrant (0–1).
struct SourceValues: Equatable {
    var velocity = 0.0
    var pressure = 0.0
    var radius = 0.0
    var initialRadius = 0.0
    var relativeRadius = 0.5
    var haveInitialRadius = false
    var haveRelativeRadius = false

    subscript(source: ModSource) -> Double {
        get {
            switch source {
            case .velocity: return velocity
            case .pressure: return pressure
            case .radius: return radius
            case .initialRadius: return initialRadius
            case .relativeRadius: return relativeRadius
            case .off: return 0
            }
        }
        set {
            switch source {
            case .velocity: velocity = newValue
            case .pressure: pressure = newValue
            case .radius: radius = newValue
            case .initialRadius: initialRadius = newValue
            case .relativeRadius: relativeRadius = newValue
            case .off: break
            }
        }
    }
}

/// BopPad → Rytm translation: a faithful port of m4l/js/core.js's runtime (docs/MAPPING.md, D7, D8). Not thread-safe:
/// the owner calls it from one queue.
final class MappingEngine {
    private struct NoteKey: Hashable { let channel: Int, note: Int }
    private struct SlotKey: Hashable { let quadrant: Int, slot: Int }
    private struct SendKey: Hashable { let channel: Int, param: String }
    private struct Held { let quadrant: Int, channel: Int, note: Int }
    private struct Smooth { var y: Double, target: Int }
    /// One quadrant's pressure roll: time since its first strike, whether it repeats, time to the next repeat.
    private struct RollState { var heldMs = 0.0, active = false, nextMs = 0.0, strikeVelocity = 0 }

    private(set) var preset: Preset
    let routing: Routing
    var macros = Array(repeating: Macro(), count: MappingConstants.slotsPerQuadrant)
    private(set) var sources = Array(repeating: SourceValues(), count: 4)
    private(set) var heldPerQuad = [0, 0, 0, 0]
    /// Strikes (claimed note-ons) per quadrant since start; roll repeats are not strikes.
    private(set) var strikeCount = [0, 0, 0, 0]
    private var active: [NoteKey: Held] = [:]
    private var outRefs = InsertionOrdered<NoteKey, Int>()
    private var smooth = InsertionOrdered<SlotKey, Smooth>()
    private var lastSent: [SendKey: Int] = [:]
    private var rolls = Array(repeating: RollState(), count: 4)
    /// D-Thing `next` actions: the index of the step the next hit plays (the unit reports nothing back).
    private var nextStep = 0

    /// - Parameters:
    ///   - preset: a validated preset
    ///   - catalog: the parameter databases
    init(preset: Preset, catalog: ParamCatalog) {
        self.preset = preset
        routing = Routing(catalog: catalog)
    }

    // MARK: input

    /// Translates one incoming channel message. Its channel (and note, for quadrants with a note filter) picks the
    /// quadrant; messages no quadrant claims, system messages and program changes are ignored.
    /// - Parameter bytes: a complete channel message
    /// - Returns: the quadrant that claimed it (nil = none) and the outgoing messages
    @discardableResult
    func route(_ bytes: [UInt8]) -> (quadrant: Int?, out: [OutMessage]) {
        var out: [OutMessage] = []
        guard bytes.count >= 2 else { return (nil, out) }
        let status = Int(bytes[0]), kind = status & 0xF0, ch = (status & 0x0F) + 1
        guard kind >= 0x80, kind != 0xF0 else { return (nil, out) }
        let d1 = Int(bytes[1]), d2 = bytes.count > 2 ? Int(bytes[2]) : 0
        var q: Int?
        if kind == 0x90 && d2 > 0 {
            q = quadrantForNote(ch, d1)
            if let q { noteOn(&out, q, ch, d1, d2) }
        } else if kind == 0x80 || kind == 0x90 {
            q = active[NoteKey(channel: ch, note: d1)]?.quadrant ?? quadrantForNote(ch, d1)
            noteOff(&out, ch, d1)
        } else if kind == 0xC0 {
            q = nil   // program/bank changes the BopPad sends on preset load would switch Rytm patterns
        } else {
            q = quadrantForChannel(ch)
            if let q { expression(&out, q, classify(status, d1, d2)) }
        }
        return (q, out)
    }

    /// Advances smoothing and pressure rolls by dtMs and returns what they send.
    func tick(_ dtMs: Double) -> [OutMessage] {
        var out: [OutMessage] = []
        for q in 0..<4 { advanceRoll(&out, q, dtMs) }
        for key in smooth.keys {
            guard var sm = smooth[key] else { continue }
            let slot = preset.quadrants[key.quadrant].mods[key.slot]
            let k = 1 - pow(slot.smoothing, dtMs / MappingConstants.smoothStepMs)
            sm.y += (Double(sm.target) - sm.y) * k
            if abs(Double(sm.target) - sm.y) < 0.5 { sm.y = Double(sm.target) }
            smooth[key] = sm
            if let dest = routing.destination(preset, key.quadrant, slot) {
                emit(&out, dest, Shaping.jsRound(sm.y), key.quadrant, key.slot)
            }
        }
        return out
    }

    /// True while any slot is gliding or a held quadrant may roll (the owner only needs to tick then).
    var needsTick: Bool { !smooth.isEmpty || (0..<4).contains { heldPerQuad[$0] > 0 && preset.quadrants[$0].roll.enabled } }

    /// Quadrants whose pressure roll is repeating now.
    var rolling: [Bool] { rolls.map(\.active) }

    // MARK: pressure roll

    private func advanceRoll(_ out: inout [OutMessage], _ q: Int, _ dtMs: Double) {
        let roll = preset.quadrants[q].roll
        guard heldPerQuad[q] > 0, roll.enabled else { rolls[q].active = false; return }
        rolls[q].heldMs += dtMs
        let pressure = sources[q].pressure
        if !rolls[q].active {
            guard rolls[q].heldMs >= Double(roll.holdMs), pressure >= roll.threshold else { return }
            rolls[q].active = true
            rolls[q].nextMs = 0
        } else if pressure < roll.threshold - RollLimits.hysteresis {
            rolls[q].active = false
            return
        }
        rolls[q].nextMs -= dtMs
        guard rolls[q].nextMs <= 0 else { return }
        let interval = roll.division.intervalMs(preset.tempo)
        rolls[q].nextMs = max(rolls[q].nextMs + interval, interval / 2)   // a late tick never bunches repeats
        let vel = roll.followPressure
            ? clamp(Int((pressure * 127).rounded()), RollLimits.minVelocity, 127) : max(rolls[q].strikeVelocity, 1)
        retrigger(&out, q, vel)
    }

    /// Plays the quadrant's sounding notes again (off, then on), leaving the held-note bookkeeping as it is.
    private func retrigger(_ out: inout [OutMessage], _ q: Int, _ vel: Int) {
        var seen = Set<NoteKey>()
        for held in active.values where held.quadrant == q && held.channel >= 1 {
            let key = NoteKey(channel: held.channel, note: held.note)
            guard seen.insert(key).inserted else { continue }
            let ch = UInt8(held.channel - 1), note = UInt8(held.note)
            out.append(OutMessage(channel: held.channel, bytes: [0x80 + ch, note, 0], quadrant: q, slot: nil, value: 0, isRoll: true))
            out.append(OutMessage(channel: held.channel, bytes: [0x90 + ch, note, UInt8(vel)], quadrant: q, slot: nil, value: vel, isRoll: true))
        }
    }

    // MARK: preset changes

    /// Swaps in an edited preset without ending held notes (D10). Quadrants whose instrument changed drop their
    /// smoothing state, as core.js assignInstrument does.
    func update(_ edited: Preset) {
        for q in 0..<4 where edited.quadrants[q].instrument != preset.quadrants[q].instrument { dropSmoothing(q) }
        preset = edited
    }

    /// Assigns an instrument to a quadrant (fixture step `assign`). Held notes end where they started.
    /// - Returns: true when the assignment changed
    @discardableResult
    func assign(_ q: Int, _ instrument: Int) -> Bool {
        let count = TargetInfo.of(preset.target, routing.catalog).instruments.count
        guard (0..<4).contains(q), (0..<count).contains(instrument), preset.quadrants[q].instrument != instrument else { return false }
        preset.quadrants[q].instrument = instrument
        dropSmoothing(q)
        return true
    }

    /// Chooses the quadrant the UI edits; playing never depends on it.
    func select(_ q: Int) {
        if (0..<4).contains(q) { preset.selected = q }
    }

    /// Replaces the preset (load, recall): sounding notes are closed first.
    /// - Returns: the note-offs to send
    func load(_ newPreset: Preset) -> [OutMessage] {
        var out: [OutMessage] = []
        for q in 0..<4 where heldPerQuad[q] > 0 { endAction(&out, q) }   // a held Fill must not outlive its preset
        out += allNotesOff()
        preset = newPreset
        lastSent = [:]
        nextStep = 0
        return out
    }

    /// Note-offs for everything still sounding; all held state is cleared.
    func allNotesOff() -> [OutMessage] {
        let out = outRefs.keys.map {
            OutMessage(channel: $0.channel, bytes: [UInt8(0x80 + $0.channel - 1), UInt8($0.note), 0], quadrant: nil, slot: nil, value: 0)
        }
        active = [:]
        outRefs.removeAll()
        smooth.removeAll()
        heldPerQuad = [0, 0, 0, 0]
        rolls = Array(repeating: RollState(), count: 4)
        return out
    }

    // MARK: core.js internals

    private func dropSmoothing(_ q: Int) {
        for s in 0..<MappingConstants.slotsPerQuadrant { smooth[SlotKey(quadrant: q, slot: s)] = nil }
    }

    private func quadrantForNote(_ ch: Int, _ note: Int) -> Int? {
        preset.quadrants.firstIndex { $0.channel == ch && ($0.note < 0 || $0.note == note) }
    }

    private func quadrantForChannel(_ ch: Int) -> Int? { preset.quadrants.firstIndex { $0.channel == ch } }

    /// Which sources an incoming non-note message carries under the input profile, with values 0–1.
    private func classify(_ status: Int, _ d1: Int, _ d2: Int) -> [(ModSource, Double)] {
        let input = preset.global.input, kind = status & 0xF0
        var found: [(ModSource, Double)] = []
        for source in InputProfile.sources {
            let spec = input[source]
            if spec.type == .cc && kind == 0xB0 && d1 == spec.cc { found.append((source, Double(d2) / 127)) }
            else if spec.type == .chanpressure && kind == 0xD0 { found.append((source, Double(d1) / 127)) }
            else if spec.type == .polypressure && kind == 0xA0 { found.append((source, Double(d2) / 127)) }
            else if spec.type == .pitchbend && kind == 0xE0 { found.append((source, Double((d2 << 7) | d1) / 16383)) }
        }
        if found.isEmpty && kind == 0xD0 && input.acceptChannelPressure { found.append((.pressure, Double(d1) / 127)) }
        if found.isEmpty && kind == 0xA0 && input.acceptPolyPressure { found.append((.pressure, Double(d2) / 127)) }
        return found
    }

    private func noteOn(_ out: inout [OutMessage], _ q: Int, _ ch: Int, _ note: Int, _ vel: Int) {
        let key = NoteKey(channel: ch, note: note)
        if active[key] != nil { noteOff(&out, ch, note) }   // a re-strike before the release: close the old one first
        sources[q].velocity = Double(vel) / 127
        strikeCount[q] += 1
        if !sources[q].haveInitialRadius { sources[q].initialRadius = sources[q].radius }
        if heldPerQuad[q] == 0 { rolls[q] = RollState(strikeVelocity: vel) }   // a fresh strike: its roll starts over
        heldPerQuad[q] += 1
        // velocity and initial-radius modulations land before the trig, so the hit already carries them (D7)
        evaluate(&out, q, [.velocity, .initialRadius])
        let target = hitTarget(&out, q, vel)
        active[key] = Held(quadrant: q, channel: target.channel, note: target.note)
        guard target.channel >= 1 else { return }
        let outKey = NoteKey(channel: target.channel, note: target.note)
        outRefs[outKey] = (outRefs[outKey] ?? 0) + 1
        out.append(OutMessage(channel: target.channel, bytes: [UInt8(0x90 + target.channel - 1), UInt8(target.note), UInt8(vel)],
                              quadrant: q, slot: nil, value: vel))
    }

    private func noteOff(_ out: inout [OutMessage], _ ch: Int, _ note: Int) {
        let key = NoteKey(channel: ch, note: note)
        guard let held = active[key] else { return }   // a note-off for a note never started (or already closed)
        active[key] = nil
        if held.channel >= 1 {
            let outKey = NoteKey(channel: held.channel, note: held.note)
            let left = (outRefs[outKey] ?? 0) - 1
            if left <= 0 {   // two quadrants on the same Rytm note: release only when both let go
                outRefs[outKey] = nil
                out.append(OutMessage(channel: held.channel, bytes: [UInt8(0x80 + held.channel - 1), UInt8(held.note), 0],
                                      quadrant: held.quadrant, slot: nil, value: 0))
            } else { outRefs[outKey] = left }
        }
        heldPerQuad[held.quadrant] -= 1
        if heldPerQuad[held.quadrant] <= 0 {
            heldPerQuad[held.quadrant] = 0
            rolls[held.quadrant].active = false
            sources[held.quadrant].haveInitialRadius = false
            sources[held.quadrant].haveRelativeRadius = false
            release(&out, held.quadrant)
        }
    }

    private func expression(_ out: inout [OutMessage], _ q: Int, _ found: [(ModSource, Double)]) {
        var which = Set<ModSource>()
        for (source, value) in found {
            sources[q][source] = value
            which.insert(source)
            if source == .initialRadius { sources[q].haveInitialRadius = true }
            if source == .relativeRadius { sources[q].haveRelativeRadius = true }
        }
        if which.contains(.radius) && !sources[q].haveRelativeRadius {   // derived: 0.5 = the strike point
            sources[q].relativeRadius = clamp(0.5 + (sources[q].radius - sources[q].initialRadius) / 2, 0, 1)
            which.insert(.relativeRadius)
        }
        evaluate(&out, q, which)
    }

    /// Evaluates every enabled slot of quadrant q whose source is in `which`.
    private func evaluate(_ out: inout [OutMessage], _ q: Int, _ which: Set<ModSource>) {
        for s in 0..<MappingConstants.slotsPerQuadrant {
            let slot = preset.quadrants[q].mods[s], macro = macros[s]
            guard slot.enabled, macro.on, which.contains(slot.source), let dest = routing.destination(preset, q, slot) else { continue }
            let target = Shaping.value(slot, macro, sources[q][slot.source])
            if slot.smoothing > 0 {
                let key = SlotKey(quadrant: q, slot: s)
                if var sm = smooth[key] { sm.target = target; smooth[key] = sm; continue }   // tick() glides towards it
                smooth[key] = Smooth(y: Double(target), target: target)
            }
            emit(&out, dest, target, q, s)
        }
    }

    // MARK: D-Thing actions (dthing_params.json `actions`, D14)

    /// The note a hit plays. A D-Thing action that is not a step sends its own message here and returns channel 0
    /// (no note); an unavailable one sends nothing.
    private func hitTarget(_ out: inout [OutMessage], _ q: Int, _ vel: Int) -> (channel: Int, note: Int) {
        let normal = routing.triggerTarget(preset, q)
        guard preset.target == .dthing else { return normal }
        let info = TargetInfo.of(.dthing, routing.catalog)
        switch info.action(preset.quadrants[q].action)?.kind {
        case .step: return normal
        case .next:
            let note = info.notes[nextStep % info.notes.count]
            nextStep = (nextStep + 1) % info.notes.count
            return (normal.channel, note)
        case .start: realtime(&out, q, MidiRealtime.start, vel)
        case .continue: realtime(&out, q, MidiRealtime.continue, vel)
        case .stop: realtime(&out, q, MidiRealtime.stop, vel)
        case .fill: setPattern(&out, q, DThingPattern.fill)
        case nil: break
        }
        return (0, 0)
    }

    /// What an action does when its quadrant's last hit ends: Fill returns the pattern to Normal.
    private func endAction(_ out: inout [OutMessage], _ q: Int) {
        guard preset.target == .dthing,
              TargetInfo.of(.dthing, routing.catalog).action(preset.quadrants[q].action)?.kind == .fill else { return }
        setPattern(&out, q, DThingPattern.normal)
    }

    private func realtime(_ out: inout [OutMessage], _ q: Int, _ status: UInt8, _ vel: Int) {
        out.append(OutMessage(channel: 0, bytes: [status], quadrant: q, slot: nil, value: vel))
    }

    /// Sends a CC17 pattern band through the same thinning as the slots, so a slot on Pattern stays in step.
    private func setPattern(_ out: inout [OutMessage], _ q: Int, _ band: Int) {
        guard let dest = routing.destination(preset, q, PresetDefaults.slot(.velocity, DThingPattern.param)) else { return }
        emit(&out, dest, band, q, nil)
    }

    private func release(_ out: inout [OutMessage], _ q: Int) {
        endAction(&out, q)
        for s in 0..<MappingConstants.slotsPerQuadrant {
            let slot = preset.quadrants[q].mods[s]
            smooth[SlotKey(quadrant: q, slot: s)] = nil
            guard slot.enabled, slot.release != .hold else { continue }
            // "original" unknown: nothing trustworthy to return to, so hold
            guard let value = slot.release == .base ? slot.base : slot.original,
                  let dest = routing.destination(preset, q, slot) else { continue }
            emit(&out, dest, value, q, s)
        }
    }

    private func emit(_ out: inout [OutMessage], _ dest: Routing.Destination, _ value: Int, _ q: Int, _ s: Int?) {
        guard dest.channel >= 1 else { return }   // channel OFF on the Rytm: the message would be ignored
        let v = clamp(value, dest.range.lowerBound, dest.range.upperBound)
        let key = SendKey(channel: dest.channel, param: dest.param.id)
        if lastSent[key] == v { return }          // no repeated values: keeps the MIDI stream thin (D8)
        lastSent[key] = v
        out.append(OutMessage(channel: dest.channel, bytes: Routing.encode(dest.encoding, channel: dest.channel, value: v),
                              quadrant: q, slot: s, value: v))
    }
}

/// MIDI system real-time bytes a D-Thing action sends.
enum MidiRealtime {
    static let start: UInt8 = 0xFA
    static let `continue`: UInt8 = 0xFB
    static let stop: UInt8 = 0xFC
}

/// The D-Thing's CC17 pattern bands that Fill switches between (dthing_params.json labels: 0 Normal, 5 Random).
enum DThingPattern {
    static let param = "dthing.pattern"
    static let normal = 0
    static let fill = 5
}
