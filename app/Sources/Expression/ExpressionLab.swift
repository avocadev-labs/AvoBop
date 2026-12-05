/// The Expression Lab's measurements (D19), kept on the engine queue next to ExpressionInput: recent raw and processed
/// values per stream, min/max, frame intervals, latency, the raw MIDI log and recent gestures. `snapshot()` hands the
/// UI a copy; nothing here touches MIDI output or sound.
struct ExpressionLab {
    /// Streams the lab draws: the pad's four plus the derived signed displacement (BEND).
    static let graphed: [LabStream] = [.pressure, .radius, .displacement, .relativeRadius]
    static let historyLength = 400          // ~4 s at the pad's 91–106 Hz frame rate
    static let logLength = 14
    static let eventLength = 24
    static let rateWindow = 32               // frame intervals averaged for the update rate

    private(set) var input = ExpressionInput()
    private var history = Array(repeating: QuadrantHistory(), count: 4)
    private var log: [LabMessage] = []
    private var events: [GestureEvent] = []
    private var transportMs = RunningStat()
    private var processUs = RunningStat()

    /// - Parameters:
    ///   - bytes: one channel message from the pad
    ///   - t: its CoreMIDI arrival time (seconds, systemUptime clock)
    ///   - now: when the engine queue picked it up (same clock)
    mutating func receive(_ bytes: [UInt8], arrivedAt t: Double, now: Double) {
        let started = LiveSnapshot.now()   // processing is timed on the real clock (`now` may be a demo's)
        let (q, found) = input.receive(bytes, at: t)
        log.append(LabMessage(at: t, bytes: bytes))
        if log.count > ExpressionLab.logLength { log.removeFirst() }
        guard let q else { return }
        events.append(contentsOf: found.map { GestureEvent(kind: $0.kind, strength: $0.strength, at: $0.at, quadrant: q) })
        if events.count > ExpressionLab.eventLength { events.removeFirst(events.count - ExpressionLab.eventLength) }
        transportMs.add((now - t) * 1000)
        if bytes[0] & 0xF0 == 0xB0, bytes[1] == UInt8(MappingConstants.inputCCs[.radius] ?? 21) {
            history[q].frame(input.quadrants[q], at: t)
        } else if bytes[0] & 0xF0 == 0x90, bytes.count > 2, bytes[2] > 0 {
            history[q].strike(input.quadrants[q].value(.velocity))
        }
        processUs.add((LiveSnapshot.now() - started) * 1e6)
    }

    mutating func refresh(at t: Double) { input.refresh(at: t) }

    /// New calibration / gesture settings; the live state is kept.
    mutating func configure(_ settings: [ExpressionInput.QuadrantSettings]) { input.settings = settings }

    /// Forgets min/max (the lab's RESET RANGE).
    mutating func resetRanges(_ q: Int) { history[q].resetRanges() }

    func snapshot(at now: Double) -> LabSnapshot {
        LabSnapshot(quadrants: (0..<4).map { q in
            let h = history[q], d = input.quadrants[q].detector.state
            return LabQuadrant(history: h.samples(), ranges: h.ranges, rateHz: h.rateHz, velocities: h.velocities,
                               gestures: d, frames: h.frames)
        }, log: log, events: events, transportMs: transportMs.mean, transportMaxMs: transportMs.max,
           processUs: processUs.mean, time: now)
    }
}

/// What a graph line shows.
enum LabStream: String, CaseIterable {
    case pressure, radius, displacement, relativeRadius

    var title: String {
        switch self {
        case .pressure: return "PRESSURE"
        case .radius: return "RADIUS"
        case .displacement: return "BEND (radius − strike point)"
        case .relativeRadius: return "RELATIVE RADIUS (pad)"
        }
    }

    /// −1…1 streams draw around a centre line.
    var isBipolar: Bool { self == .displacement }
}

struct LabSample: Equatable {
    var t: Double
    var raw: Double
    var value: Double
}

struct LabRange: Equatable {
    var min = Double.infinity
    var max = -Double.infinity
    mutating func add(_ x: Double) { min = Swift.min(min, x); max = Swift.max(max, x) }
}

struct LabMessage: Equatable {
    let at: Double
    let bytes: [UInt8]
}

struct LabQuadrant: Equatable {
    var history: [LabStream: [LabSample]] = [:]
    /// Raw min/max per stream since the last reset (0–1; displacement −1…1).
    var ranges: [LabStream: LabRange] = [:]
    var rateHz = 0.0
    /// The last strikes' velocities, newest last (raw 0–1).
    var velocities: [Double] = []
    var gestures = GestureState()
    var frames = 0

    /// Pressure noise over the last `count` frames, in 7-bit steps: the raw value's deviation from the processed one,
    /// so a deliberate swell is not counted as jitter (with smoothing off, both are 0).
    func jitter(_ count: Int = 40) -> (pp: Double, std: Double) {
        let d = (history[.pressure] ?? []).suffix(count).map { ($0.raw - $0.value) * 127 }
        guard d.count > 2, let lo = d.min(), let hi = d.max() else { return (0, 0) }
        let mean = d.reduce(0, +) / Double(d.count)
        return (hi - lo, (d.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(d.count)).squareRoot())
    }
}

struct LabSnapshot: Equatable {
    var quadrants = Array(repeating: LabQuadrant(), count: 4)
    var log: [LabMessage] = []
    var events: [GestureEvent] = []
    /// CoreMIDI arrival → engine queue (ms), and the expression processing per message (µs).
    var transportMs = 0.0
    var transportMaxMs = 0.0
    var processUs = 0.0
    var time = 0.0
}

/// A fixed-size ring per stream, so recording a frame never allocates.
private struct QuadrantHistory {
    private var rings: [[LabSample]] = Array(repeating: Array(repeating: LabSample(t: -1, raw: 0, value: 0),
                                                              count: ExpressionLab.historyLength), count: LabStream.allCases.count)
    private var head = 0
    private var count = 0
    private var lastFrame = -Double.infinity
    private var intervals = RunningStat(window: ExpressionLab.rateWindow)
    private(set) var ranges: [LabStream: LabRange] = [:]
    private(set) var velocities: [Double] = []
    private(set) var frames = 0

    var rateHz: Double { intervals.mean > 0 ? 1 / intervals.mean : 0 }

    mutating func frame(_ q: ExpressionInput.Quadrant, at t: Double) {
        let state = q.detector.state
        let values: [(Double, Double)] = [
            (q.value(.pressure).raw, q.value(.pressure).value),
            (q.value(.radius).raw, q.value(.radius).value),
            (clamp(q.value(.radius).raw - state.strikeRadius, -1, 1), state.displacement),
            (q.value(.relativeRadius).raw, q.value(.relativeRadius).value),
        ]
        for (i, v) in values.enumerated() {
            rings[i][head] = LabSample(t: t, raw: v.0, value: v.1)
            ranges[LabStream.allCases[i], default: LabRange()].add(v.0)
        }
        head = (head + 1) % ExpressionLab.historyLength
        count = min(count + 1, ExpressionLab.historyLength)
        let gap = t - lastFrame
        if gap < 0.05 { intervals.add(gap) }   // inside a touch; a pause is not a frame interval
        lastFrame = t
        frames += 1
    }

    mutating func strike(_ v: ConditionedValue) {
        velocities.append(v.raw)
        if velocities.count > 16 { velocities.removeFirst() }
    }

    mutating func resetRanges() { ranges = [:]; velocities = [] }

    func samples() -> [LabStream: [LabSample]] {
        var out: [LabStream: [LabSample]] = [:]
        for (i, s) in LabStream.allCases.enumerated() {
            out[s] = (0..<count).map { rings[i][(head - count + $0 + ExpressionLab.historyLength) % ExpressionLab.historyLength] }
        }
        return out
    }
}

/// Mean and max over the last `window` values.
struct RunningStat {
    private var values: [Double] = []
    private var next = 0
    let window: Int

    init(window: Int = 200) { self.window = window; values.reserveCapacity(window) }

    mutating func add(_ x: Double) {
        if values.count < window { values.append(x) } else { values[next] = x }
        next = (next + 1) % window
    }

    var mean: Double { values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count) }
    var max: Double { values.max() ?? 0 }
}
