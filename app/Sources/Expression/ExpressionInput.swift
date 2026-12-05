/// The Native Expression Profile's MIDI (D18) → conditioned streams and gestures per quadrant (D19). Channel q+1 =
/// quadrant q; CC 22 (initial radius) arrives just before the note-on; each 11 ms frame is CC 20 pressure, CC 21
/// radius, CC 23 relative radius (+ Pitch Bend, ignored: it carries the same 7 bits). Not thread-safe: one queue.
struct ExpressionInput {
    static let streams: [ModSource] = [.velocity, .pressure, .radius, .initialRadius, .relativeRadius]

    /// One quadrant's settings: a calibration per stream and the gesture thresholds.
    struct QuadrantSettings: Equatable {
        var calibration: [ModSource: Calibration] = [:]
        var gestures = GestureSettings()

        func calibration(_ s: ModSource) -> Calibration { calibration[s] ?? ExpressionInput.defaultCalibration(s) }
    }

    /// One quadrant's live state.
    struct Quadrant {
        var streams: [ModSource: StreamConditioner] = [:]
        var detector = GestureDetector()

        func value(_ s: ModSource) -> ConditionedValue { streams[s]?.current ?? ConditionedValue() }
    }

    var settings = Array(repeating: QuadrantSettings(), count: 4)
    private(set) var quadrants = Array(repeating: Quadrant(), count: 4)
    /// Messages taken per quadrant (the lab's update-rate meter).
    private(set) var messageCount = [0, 0, 0, 0]

    /// Velocity and initial radius pass unsmoothed: each is one value per strike.
    static func defaultCalibration(_ s: ModSource) -> Calibration {
        var c = Calibration()
        if s == .velocity || s == .initialRadius { c.smoothing = .off }
        return c
    }

    /// Takes one channel message from the pad.
    /// - Parameters:
    ///   - bytes: a complete channel message
    ///   - t: arrival time, seconds
    /// - Returns: the quadrant it belonged to (nil = not a Native-profile message) and any gesture events
    mutating func receive(_ bytes: [UInt8], at t: Double) -> (quadrant: Int?, events: [GestureEvent]) {
        guard bytes.count >= 2 else { return (nil, []) }
        let q = Int(bytes[0] & 0x0F), kind = bytes[0] & 0xF0
        guard q < 4 else { return (nil, []) }
        let d1 = Int(bytes[1]), d2 = bytes.count > 2 ? Int(bytes[2]) : 0
        let set = settings[q]
        messageCount[q] += 1
        switch kind {
        case 0x90 where d2 > 0:
            for s in [ModSource.pressure, .radius, .relativeRadius] { quadrants[q].streams[s, default: StreamConditioner()].restart() }
            let v = feed(q, .velocity, Double(d2) / 127, t)
            let r = quadrants[q].value(.initialRadius).value
            return (q, quadrants[q].detector.strike(v, radius: r, at: t, set.gestures))
        case 0x80, 0x90:
            return (q, quadrants[q].detector.lift(at: t, set.gestures))
        case 0xB0:
            guard let source = MappingConstants.inputCCs.first(where: { $0.value == d1 })?.key else { return (q, []) }
            feed(q, source, Double(d2) / 127, t)
            guard source == .radius else { return (q, []) }   // the radius closes a frame (pressure came first)
            let p = quadrants[q].value(.pressure).value, r = quadrants[q].value(.radius).value
            return (q, quadrants[q].detector.frame(pressure: p, radius: r, at: t, set.gestures))
        default:
            return (q, [])
        }
    }

    /// Re-evaluates time-based gestures (a finished roll) without input.
    mutating func refresh(at t: Double) {
        for q in 0..<4 { quadrants[q].detector.refresh(at: t, settings[q].gestures) }
    }

    @discardableResult
    private mutating func feed(_ q: Int, _ s: ModSource, _ raw: Double, _ t: Double) -> Double {
        quadrants[q].streams[s, default: StreamConditioner()].feed(raw, at: t, settings[q].calibration(s))
    }
}
