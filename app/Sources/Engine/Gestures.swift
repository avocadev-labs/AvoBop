/// A BopPad gesture the app can play itself: the TRIGGER tests, auditions and on-screen pads.
enum Gesture: Equatable {
    /// A short hard hit: strike, a pressure spike, release.
    case tap(velocity: Int)
    /// A deliberate hold: strike, pressure ramping up past the roll threshold, release.
    case hold(velocity: Int, pressure: Double)
    /// Only the strike (the release comes later, as `.release`).
    case press(velocity: Int)
    case release
}

/// The messages a gesture is made of, timed, on the quadrant's own channel and note and in the preset's input
/// profile, so they reach the engine exactly like the pad's own.
enum GestureScript {
    /// The note a quadrant without a note filter is struck with.
    static let anyNote = 60
    private static let rampSteps = 10
    private static let rampSeconds = 0.25

    /// - Parameters:
    ///   - gesture: what to play
    ///   - preset: the active preset (channels, note filters, input profile)
    ///   - q: quadrant 0–3
    /// - Returns: (seconds from now, bytes) in time order
    static func messages(_ gesture: Gesture, preset: Preset, quadrant q: Int) -> [(delay: Double, bytes: [UInt8])] {
        let quad = preset.quadrants[q]
        let ch = UInt8(quad.channel - 1), note = UInt8(quad.note >= 0 ? quad.note : anyNote)
        let on = { (v: Int) in [0x90 | ch, note, UInt8(clamp(v, 1, 127))] }
        let off: [UInt8] = [0x80 | ch, note, 0]
        let press = { (p: Double) in pressure(preset.global.input, ch, note, p) }
        switch gesture {
        case .press(let v): return [(0, on(v))]
        case .release: return press(0).map { (0, $0) } + [(0, off)]
        case .tap(let v):
            let t = AppConstants.Timing.tapSeconds
            return [(0, on(v))] + press(0.9).map { (0.005, $0) } + press(0).map { (t - 0.01, $0) } + [(t, off)]
        case .hold(let v, let peak):
            let t = AppConstants.Timing.holdSeconds
            let ramp = (1...rampSteps).flatMap { i in
                press(peak * Double(i) / Double(rampSteps)).map { (rampSeconds * Double(i) / Double(rampSteps), $0) }
            }
            return [(0, on(v))] + ramp + press(0).map { (t - 0.01, $0) } + [(t, off)]
        }
    }

    /// One pressure value as the input profile reads it (empty when the profile takes no pressure at all).
    static func pressure(_ input: InputProfile, _ ch: UInt8, _ note: UInt8, _ p: Double) -> [[UInt8]] {
        let v = UInt8(clamp(Int((p * 127).rounded()), 0, 127))
        switch input.pressure.type {
        case .cc: return [[0xB0 | ch, UInt8(input.pressure.cc), v]]
        case .chanpressure: return [[0xD0 | ch, v]]
        case .polypressure: return [[0xA0 | ch, note, v]]
        case .pitchbend:
            let bend = Int((p * 16383).rounded())
            return [[0xE0 | ch, UInt8(bend & 0x7F), UInt8(bend >> 7)]]
        case .none: return input.acceptChannelPressure ? [[0xD0 | ch, v]] : []
        }
    }
}
