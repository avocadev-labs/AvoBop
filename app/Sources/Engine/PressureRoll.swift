import Foundation

/// One repeat the roll plays: the quadrant's own trigger at this velocity, due at grid time `at`.
struct RollHit: Equatable {
    let quadrant: Int
    let velocity: Int
    /// When it must sound (seconds, the caller's clock): a grid line slightly in the future.
    let at: Double
}

/// Pressure roll (D16, app only, not part of core.js): after a hit, keeping the hand on the pad and pressing repeats
/// the hit on a tempo grid; pressure sets each repeat's velocity; releasing stops at once. The original hit is never
/// delayed: it goes out through MappingEngine as usual, the roll only adds repeats after it.
///
/// Gesture rule: a roll starts only when the note is still held `armSeconds` after the strike AND the smoothed
/// pressure has reached `startPressure`. A tap (short hold) or a hard strike (a pressure spike that decays within the
/// arm time) therefore stays one hit.
///
/// Timing: a repeat is decided `lookaheadSeconds` before its grid line and handed out with that exact time, so the
/// outputs (CoreMIDI timestamps, the sampler's start time) play it on the grid however late the wake-up timer
/// fires (measured up to 15 ms under load). A release inside that window must unschedule it (LiveEngine does).
/// Time is passed in (seconds), so all of this is tested without clocks.
struct PressureRoll {
    struct Settings: Equatable {
        var bpm = AppConstants.Roll.bpm
        var stepsPerBeat = AppConstants.Roll.stepsPerBeat
        var armSeconds = AppConstants.Roll.armSeconds
        var startPressure = AppConstants.Roll.startPressure
        var stopPressure = AppConstants.Roll.stopPressure
        var smoothingSeconds = AppConstants.Roll.smoothingSeconds
        var minVelocity = AppConstants.Roll.minVelocity
        var maxVelocity = AppConstants.Roll.maxVelocity
        var lookaheadSeconds = AppConstants.Roll.lookaheadSeconds

        var stepSeconds: Double { 60 / bpm / stepsPerBeat }
    }

    enum Phase: Equatable {
        case idle
        /// Struck and still held, not repeating (waiting for the arm time or for pressure).
        case held
        /// Repeating; `next` = the grid time of the next repeat.
        case rolling(next: Double)
    }

    /// Pressure as a one-pole low-pass between irregular CC events: `raw` is held from `at`, starting from `from`.
    private struct Smoothed {
        var raw = 0.0, from = 0.0, at = 0.0
    }

    /// One quadrant's gesture rule (TRIGGER): the smoothed pressure that starts its roll, the lower one that pauses
    /// it, and how long a hit must stay held first.
    struct QuadrantRule: Equatable {
        var startPressure: Double
        var stopPressure: Double
        var armSeconds: Double

        /// A quadrant's rule from its threshold; the stop level keeps the default gap below it.
        static func of(_ quadrant: Quadrant) -> QuadrantRule {
            QuadrantRule(startPressure: quadrant.rollThreshold,
                         stopPressure: max(0.01, quadrant.rollThreshold - AppConstants.Roll.hysteresis),
                         armSeconds: Double(quadrant.rollHoldMs) / 1000)
        }
    }

    private(set) var settings: Settings
    private(set) var rules: [QuadrantRule]
    /// Grid origin: every repeat lands on origin + n·step, so rolls on different quadrants stay in time together.
    let origin: Double
    private(set) var phases = Array(repeating: Phase.idle, count: 4)
    private var struckAt = Array(repeating: 0.0, count: 4)
    private var pressure = Array(repeating: Smoothed(), count: 4)

    /// - Parameters:
    ///   - origin: the grid's start time (seconds, same clock as every later call)
    ///   - settings: tempo, gesture thresholds, velocity range, lookahead
    init(origin: Double, settings: Settings = Settings()) {
        self.origin = origin
        self.settings = settings
        rules = Array(repeating: QuadrantRule(startPressure: settings.startPressure, stopPressure: settings.stopPressure,
                                              armSeconds: settings.armSeconds), count: 4)
    }

    /// Takes a kit's tempo and its quadrants' thresholds and hold times. Rolling quadrants keep going; a tempo
    /// change applies from the next repeat.
    mutating func configure(from preset: Preset) {
        settings.bpm = preset.tempo
        rules = preset.quadrants.map(QuadrantRule.of)
    }

    // MARK: input

    /// A new hit on quadrant q: any roll there stops; the new hit may arm one again.
    mutating func strike(_ q: Int, at t: Double) {
        phases[q] = .held
        struckAt[q] = t
        pressure[q] = Smoothed(raw: pressure[q].raw, from: 0, at: t)   // the climb starts again at the strike
    }

    /// A pressure value 0–1 for quadrant q (the pad's pressure modline, as MappingEngine read it).
    mutating func pressure(_ q: Int, _ value: Double, at t: Double) {
        pressure[q] = Smoothed(raw: value, from: smoothed(q, t), at: t)
    }

    /// The quadrant's last note ended: no further repeats (one already handed out is the caller's to unschedule).
    mutating func release(_ q: Int) { phases[q] = .idle }

    /// Every quadrant back to idle (preset change, panic).
    mutating func cancelAll() { phases = Array(repeating: .idle, count: 4) }

    // MARK: time

    /// Advances to time t: starts or pauses rolls and returns the repeats due within the lookahead (at most one per
    /// quadrant, so a late wake never bursts).
    mutating func wake(at t: Double) -> [RollHit] {
        var hits: [RollHit] = []
        for q in 0..<4 {
            let rule = rules[q]
            if phases[q] == .held, t >= struckAt[q] + rule.armSeconds, smoothed(q, t) >= rule.startPressure {
                phases[q] = .rolling(next: gridAfter(t))
            }
            guard case .rolling(let next) = phases[q], t >= next - settings.lookaheadSeconds - Self.earlyTolerance else { continue }
            let p = smoothed(q, next)   // the pressure as it will be at the grid line (the raw value held until then)
            if p < rule.stopPressure { phases[q] = .held; continue }
            hits.append(RollHit(quadrant: q, velocity: velocity(p, stop: rule.stopPressure), at: next))
            phases[q] = .rolling(next: max(next + settings.stepSeconds, gridAfter(t)))
        }
        return hits
    }

    /// When wake(at:) must run next; nil = nothing pending until the next input.
    func nextWake(after t: Double) -> Double? {
        (0..<4).compactMap { q -> Double? in
            switch phases[q] {
            case .idle: return nil
            case .rolling(let next): return next - settings.lookaheadSeconds
            case .held:
                let armed = struckAt[q] + rules[q].armSeconds
                guard let reach = timeToReach(q, rules[q].startPressure, after: t) else { return nil }
                return max(armed, reach)
            }
        }.min()
    }

    /// Repeat velocity for a smoothed pressure: stop pressure → minVelocity, full pressure → maxVelocity.
    /// - Parameters:
    ///   - p: smoothed pressure 0–1
    ///   - stop: the quadrant's stop pressure (nil = the default)
    func velocity(_ p: Double, stop: Double? = nil) -> Int {
        let s = settings, low = stop ?? s.stopPressure, x = clamp((p - low) / (1 - low), 0, 1)
        return Int((Double(s.minVelocity) + Double(s.maxVelocity - s.minVelocity) * x).rounded())
    }

    func isRolling(_ q: Int) -> Bool {
        if case .rolling = phases[q] { return true }
        return false
    }

    // MARK: internals

    /// A timer firing this much early still counts as on time (avoids a second wake microseconds later).
    private static let earlyTolerance = 0.0005

    private func smoothed(_ q: Int, _ t: Double) -> Double {
        let s = pressure[q], dt = max(0, t - s.at)
        return s.raw + (s.from - s.raw) * exp(-dt / settings.smoothingSeconds)
    }

    /// The first time ≥ t the smoothed pressure is at or above level; nil when the held raw value never gets there.
    private func timeToReach(_ q: Int, _ level: Double, after t: Double) -> Double? {
        let s = pressure[q], now = smoothed(q, t)
        if now >= level { return t }
        guard s.raw > level else { return nil }
        // a hair late, so rounding never wakes just below the level and spins
        return s.at + settings.smoothingSeconds * log((s.from - s.raw) / (level - s.raw)) + Self.earlyTolerance
    }

    /// The first grid line strictly after t.
    private func gridAfter(_ t: Double) -> Double {
        let step = settings.stepSeconds
        return origin + (floor((t - origin) / step) + 1) * step
    }
}
