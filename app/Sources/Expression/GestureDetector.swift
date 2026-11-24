/// Gesture recognition on one quadrant (D19), from what the pad really sends (docs/EXPRESSION_RESEARCH.md): a note-on
/// with velocity (initial radius just before it), then one frame of pressure and radius every ~11 ms while touched,
/// then the note-off. Values are the conditioned 0–1 streams. Pure value type: one per quadrant on the engine queue.
enum GestureKind: String, CaseIterable {
    case strike, press, slide, bend, roll, scrub, release, choke
}

/// Thresholds of one quadrant (edited in the EXPRESSION tab). Defaults: first guesses from capture 1.
struct GestureSettings: Equatable {
    /// PRESS: held this long with pressure at least `pressLevel` (a strike's own pressure spike lasts ≤ 2 frames).
    var pressHoldSeconds = 0.12
    var pressLevel = 0.15
    /// Landing transient: radius jumps on the first frames of a touch (capture 1), so motion gestures wait this long
    /// and measure from the first frame's radius.
    var settleSeconds = 0.03
    /// SLIDE / BEND: radial displacement from the strike point that counts as moving (radius p-p jitter ≈ 0.05).
    var slideDistance = 0.08
    /// SCRUB: radial speed (radius units per second, smoothed) that counts as scrubbing, once the finger has also
    /// moved at least slideDistance.
    var scrubSpeed = 0.8
    /// ROLL: strikes closer than this in a row, at least `rollStrikes` of them.
    var rollGapSeconds = 0.13
    var rollStrikes = 3
    /// CHOKE: a soft landing (velocity under `chokeVelocity`) that squeezes past `chokePressure` within `chokeSeconds`.
    var chokeVelocity = 0.25
    var chokePressure = 0.45
    var chokeSeconds = 0.09
    /// RELEASE: pressure lost per second over the last frames that reads as a quick flick (vs a slow lift).
    var flickRate = 4.0
}

/// What one quadrant is doing now, plus the continuous features the expression modes read.
struct GestureState: Equatable {
    var held = false
    var velocity = 0.0
    var pressure = 0.0
    var radius = 0.0
    var strikeRadius = 0.0
    /// Signed radius − strike radius (−1…1): BEND reads this.
    var displacement = 0.0
    /// Smoothed radial speed (units/s, signed).
    var radialSpeed = 0.0
    /// Strikes in the current fast run (ROLL when ≥ rollStrikes).
    var runLength = 0
    /// Release speed 0–1 of the last lift (1 = flick).
    var releaseSpeed = 0.0
    var active: Set<GestureKind> = []
}

/// A momentary gesture (strike, release, choke) with its strength 0–1.
struct GestureEvent: Equatable {
    let kind: GestureKind
    let strength: Double
    let at: Double
    /// Set by the lab (−1 = the detector's own quadrant).
    var quadrant = -1
}

struct GestureDetector {
    private(set) var state = GestureState()
    private var strikeAt = -Double.infinity
    private var lastStrikeAt = -Double.infinity
    private var lastFrameAt = -Double.infinity
    private var choked = false
    /// The first frame's radius has replaced the CC 22 strike point.
    private var anchored = false
    /// Pressure a few frames back, for the release slope.
    private var recentPressure: [(t: Double, p: Double)] = []
    private static let releaseWindow = 4
    private static let speedSmoothing = 0.5

    /// A note-on.
    mutating func strike(_ velocity: Double, radius: Double, at t: Double, _ s: GestureSettings) -> [GestureEvent] {
        state.runLength = t - lastStrikeAt < s.rollGapSeconds ? state.runLength + 1 : 1
        lastStrikeAt = t
        strikeAt = t
        choked = false
        anchored = false
        recentPressure.removeAll(keepingCapacity: true)
        state.held = true
        state.velocity = velocity
        state.strikeRadius = radius
        state.radius = radius
        state.displacement = 0
        state.radialSpeed = 0
        state.pressure = 0
        lastFrameAt = t
        classify(t, s)
        return [GestureEvent(kind: .strike, strength: velocity, at: t)]
    }

    /// One frame of pressure and radius while touched.
    mutating func frame(pressure: Double, radius: Double, at t: Double, _ s: GestureSettings) -> [GestureEvent] {
        guard state.held else { return [] }
        if !anchored { state.strikeRadius = radius; state.radius = radius; anchored = true }
        let dt = max(t - lastFrameAt, 1e-3)
        let settled = t - strikeAt >= s.settleSeconds
        let speed = settled ? (radius - state.radius) / dt : 0
        state.radialSpeed += GestureDetector.speedSmoothing * (speed - state.radialSpeed)
        if !settled { state.strikeRadius = radius }   // the strike point is where the finger settles
        lastFrameAt = t
        state.pressure = pressure
        state.radius = radius
        state.displacement = clamp(radius - state.strikeRadius, -1, 1)
        recentPressure.append((t, pressure))
        if recentPressure.count > GestureDetector.releaseWindow { recentPressure.removeFirst() }
        var events: [GestureEvent] = []
        if !choked && state.velocity < s.chokeVelocity && t - strikeAt <= s.chokeSeconds && pressure >= s.chokePressure {
            choked = true
            events.append(GestureEvent(kind: .choke, strength: pressure, at: t))
        }
        classify(t, s)
        return events
    }

    /// The note-off: RELEASE with how fast the pressure fell before the lift.
    mutating func lift(at t: Double, _ s: GestureSettings) -> [GestureEvent] {
        guard state.held else { return [] }
        let rate: Double
        if let first = recentPressure.first, let peak = recentPressure.map(\.p).max(), t > first.t {
            rate = peak / (t - first.t)   // everything left at the peak is lost by the note-off
        } else { rate = s.flickRate }
        state.releaseSpeed = clamp(rate / s.flickRate, 0, 1)
        state.held = false
        state.pressure = 0
        state.radialSpeed = 0
        classify(t, s)
        return [GestureEvent(kind: .release, strength: state.releaseSpeed, at: t)]
    }

    /// Re-evaluates time-based gestures with no new input (a ROLL ends when the next strike does not come).
    mutating func refresh(at t: Double, _ s: GestureSettings) { classify(t, s) }

    private mutating func classify(_ t: Double, _ s: GestureSettings) {
        var a: Set<GestureKind> = []
        if state.held {
            if t - strikeAt >= s.pressHoldSeconds && state.pressure >= s.pressLevel { a.insert(.press) }
            let moved = abs(state.displacement) >= s.slideDistance
            if moved { a.formUnion([.slide, .bend]) }
            if moved && abs(state.radialSpeed) >= s.scrubSpeed { a.insert(.scrub) }
            if choked { a.insert(.choke) }
        }
        if state.runLength >= s.rollStrikes && t - lastStrikeAt < s.rollGapSeconds { a.insert(.roll) }
        state.active = a
    }
}
