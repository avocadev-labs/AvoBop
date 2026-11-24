/// Gestures from synthetic touches at the pad's real frame rate (11 ms, docs/EXPRESSION_RESEARCH.md).
enum GestureTests {
    static let frame = 0.011
    static let s = GestureSettings()

    /// A touch: strike, then frames from `pressure(i)` / `radius(i)`, then a lift. Returns every event and the
    /// gestures that were active at any point.
    static func touch(_ d: inout GestureDetector, at t0: Double, velocity: Double, frames: Int,
                      pressure: (Int) -> Double, radius: (Int) -> Double = { _ in 0.3 })
        -> (events: [GestureKind], seen: Set<GestureKind>, end: Double) {
        var events = d.strike(velocity, radius: radius(0), at: t0, s).map(\.kind)
        var seen = d.state.active
        var t = t0
        for i in 0..<frames {
            t += frame
            events += d.frame(pressure: pressure(i), radius: radius(i), at: t, s).map(\.kind)
            seen.formUnion(d.state.active)
        }
        t += frame
        events += d.lift(at: t, s).map(\.kind)
        return (events, seen, t)
    }

    static func run(_ check: Check) {
        var d = GestureDetector()
        // a hard short strike: pressure spike for 2 frames → STRIKE + RELEASE only
        let hit = touch(&d, at: 1, velocity: 0.9, frames: 3, pressure: { [0.6, 0.3, 0.05][$0] })
        check.eq(hit.events, [.strike, .release], "strike: one strike, one release")
        check.ok(hit.seen.isDisjoint(with: [.press, .slide, .choke, .roll]), "strike: no press/slide/choke/roll")

        // a hold: pressure 0.4 for 0.5 s → PRESS, no slide
        let hold = touch(&d, at: 3, velocity: 0.5, frames: 45, pressure: { _ in 0.4 })
        check.ok(hold.seen.contains(.press) && !hold.seen.contains(.slide), "press: detected, no slide")

        // a slow slide outwards with light pressure → SLIDE + BEND, displacement positive, no SCRUB
        let slide = touch(&d, at: 5, velocity: 0.4, frames: 60, pressure: { _ in 0.2 }, radius: { 0.2 + Double($0) * 0.004 })
        check.ok(slide.seen.isSuperset(of: [.slide, .bend]) && !slide.seen.contains(.scrub), "slide: slide+bend, not scrub")
        // a fast sweep → SCRUB
        let sweep = touch(&d, at: 7, velocity: 0.4, frames: 12, pressure: { _ in 0.2 }, radius: { 0.1 + Double($0) * 0.05 })
        check.ok(sweep.seen.contains(.scrub), "scrub: fast sweep")

        // a soft landing that squeezes hard at once → CHOKE
        let grab = touch(&d, at: 9, velocity: 0.1, frames: 10, pressure: { min(1, Double($0 + 1) * 0.25) })
        check.ok(grab.events.contains(.choke), "choke: soft landing + squeeze")
        check.ok(!hit.events.contains(.choke) && !hold.events.contains(.choke), "choke: not on strike or hold")

        // finger roll: 4 taps 90 ms apart → ROLL from the third on, gone after a pause
        var t = 11.0
        var rolled = false
        for _ in 0..<4 {
            let r = touch(&d, at: t, velocity: 0.3, frames: 2, pressure: { _ in 0.1 })
            rolled = rolled || r.seen.contains(.roll) || d.state.active.contains(.roll)
            t += 0.09
        }
        check.ok(rolled && d.state.runLength == 4, "roll: 4 fast taps")
        d.refresh(at: t + 0.5, s)
        check.ok(!d.state.active.contains(.roll), "roll ends after a pause")

        // release speed: slow fade vs flick
        _ = touch(&d, at: 20, velocity: 0.5, frames: 30, pressure: { max(0, 0.5 - Double($0) * 0.017) })
        let slow = d.state.releaseSpeed
        _ = touch(&d, at: 22, velocity: 0.5, frames: 30, pressure: { _ in 0.5 })
        let flick = d.state.releaseSpeed
        check.ok(flick > 0.9 && slow < 0.5, "release: flick \(flick) vs slow lift \(slow)")
    }
}
