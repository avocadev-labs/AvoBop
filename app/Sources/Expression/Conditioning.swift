import Foundation

/// How one expression source of one quadrant is turned from the pad's raw value into a musical one (D19): the
/// calibrated range, a dead zone, a response curve and adaptive smoothing. Edited per quadrant in the EXPRESSION tab.
struct Calibration: Equatable {
    /// Raw values (0–1) mapped to 0 and 1: what this quadrant really reaches.
    var floor = 0.0
    var ceiling = 1.0
    /// Fraction of the calibrated range at the bottom that reads as 0 (rest noise, a finger merely resting).
    var deadZone = 0.0
    /// Exponent of the response: < 1 more sensitive at the light end, > 1 more at the hard end, 1 linear.
    var curve = 1.0
    var smoothing = Smoothing()
}

/// 1€ filter settings (Casiez et al. 2012): a low cutoff while the value is still removes jitter, the cutoff rises
/// with speed so fast moves are not delayed. minCutoff 0 = no smoothing.
struct Smoothing: Equatable {
    /// Hz at rest: lower = steadier holds.
    var minCutoff = 2.0
    /// How fast the cutoff opens with speed (per unit/s): higher = less lag on fast moves.
    var beta = 5.0
    /// Hz of the speed estimate's own low-pass.
    var derivativeCutoff = 10.0

    static let off = Smoothing(minCutoff: 0, beta: 0, derivativeCutoff: 1)
}

/// Calibration, dead zone and curve: the instantaneous part of the chain (no state).
enum ResponseShape {
    /// - Parameters:
    ///   - raw: the pad's value 0–1
    ///   - c: the calibration
    /// - Returns: 0–1
    static func apply(_ raw: Double, _ c: Calibration) -> Double {
        let span = max(c.ceiling - c.floor, 1e-6)
        let x = clamp((raw - c.floor) / span, 0, 1)
        let dz = clamp(c.deadZone, 0, 0.95)
        guard x > dz else { return 0 }
        return pow((x - dz) / (1 - dz), max(c.curve, 0.05))
    }
}

/// The adaptive smoothing of one stream. Value type, no allocation: one per quadrant and source on the engine queue.
struct OneEuroFilter {
    private var value: Double?
    private var speed = 0.0
    private var lastTime = 0.0

    /// Clears the state, so the next sample passes unfiltered (a new strike must not glide up from the last one).
    mutating func reset() { value = nil; speed = 0 }

    /// - Parameters:
    ///   - x: the new sample
    ///   - t: its time in seconds (monotonic)
    ///   - s: settings
    /// - Returns: the smoothed value
    mutating func filter(_ x: Double, at t: Double, _ s: Smoothing) -> Double {
        guard s.minCutoff > 0, let previous = value else { value = x; lastTime = t; return x }
        let dt = max(t - lastTime, 1e-4)
        lastTime = t
        let rawSpeed = (x - previous) / dt
        speed += OneEuroFilter.alpha(s.derivativeCutoff, dt) * (rawSpeed - speed)
        let cutoff = s.minCutoff + s.beta * abs(speed)
        let y = previous + OneEuroFilter.alpha(cutoff, dt) * (x - previous)
        value = y
        return y
    }

    private static func alpha(_ cutoff: Double, _ dt: Double) -> Double {
        let tau = 1 / (2 * Double.pi * cutoff)
        return 1 / (1 + tau / dt)
    }
}

/// One stream as the lab shows it: the raw value, the processed value and when it last changed.
struct ConditionedValue: Equatable {
    var raw = 0.0
    var value = 0.0
    var at = -Double.infinity
}

/// Raw → processed for one stream: shape, then smoothing.
struct StreamConditioner {
    private(set) var current = ConditionedValue()
    private var smoother = OneEuroFilter()

    /// - Parameters:
    ///   - raw: the pad's value 0–1
    ///   - t: arrival time, seconds
    ///   - c: this quadrant's calibration of this source
    /// - Returns: the processed value
    @discardableResult
    mutating func feed(_ raw: Double, at t: Double, _ c: Calibration) -> Double {
        let y = clamp(smoother.filter(ResponseShape.apply(raw, c), at: t, c.smoothing), 0, 1)
        current = ConditionedValue(raw: raw, value: y, at: t)
        return y
    }

    /// A new touch: no glide from the previous one, the value restarts at 0.
    mutating func restart() {
        smoother.reset()
        current.value = 0
    }
}
