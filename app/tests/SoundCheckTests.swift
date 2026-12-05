import Foundation

/// The sound detector (D20) on synthetic input: 1.33 ms slices (64 frames at 48 kHz), quiet floor at -70 dBFS.
enum SoundCheckTests {
    static let slice = 64.0 / 48_000
    static let quiet: Float = 0.0003   // ≈ -70 dBFS

    /// Slices from t0 for `seconds`; `level(t)` gives the peak at each slice's offset from t0.
    static func input(from t0: Double, seconds: Double, level: (Double) -> Float) -> [LevelFrame] {
        stride(from: 0.0, to: seconds, by: slice).map { LevelFrame(time: t0 + $0, peak: level($0)) }
    }

    /// A drum hit `after` seconds into the input: instant attack, 40 dB/100 ms decay to the floor.
    static func hit(at onset: Double, peak: Float = 0.5) -> (Double) -> Float {
        { t in t < onset ? quiet : max(quiet, peak * Float(pow(10.0, -(t - onset) * 20))) }
    }

    static func run(_ check: Check) {
        // a strike answered 7 ms later
        var c = SoundCheck()
        c.strike(0, at: 10)
        c.audio(input(from: 9.9, seconds: 0.5, level: hit(at: 0.107)))
        c.evaluate(now: 10.5)
        guard case .heard(let latency, let peak)? = c.quadrants[0].last?.outcome else {
            check.ok(false, "heard: strike answered"); return
        }
        check.ok(abs(latency - 7) < 1.5, "heard: latency ≈ 7 ms (\(latency))")
        check.ok(abs(peak - (-6)) < 1, "heard: peak ≈ -6 dB (\(peak))")
        check.eq(c.quadrants[0].heard, 1, "heard: counted")
        check.eq(c.strays, 0, "heard: no stray")

        // no sound: silent once the window passed, not before
        var s = SoundCheck()
        s.strike(2, at: 20)
        s.audio(input(from: 19.9, seconds: 0.2, level: { _ in quiet }))
        s.evaluate(now: 20.1)
        check.eq(s.quadrants[2].last?.outcome, .waiting, "silent: still waiting inside the window")
        s.audio(input(from: 20.1, seconds: 0.3, level: { _ in quiet }))
        s.evaluate(now: 20.4)
        check.eq(s.quadrants[2].last?.outcome, .silent, "silent: after the window")
        check.eq(s.quadrants[2].silent, 1, "silent: counted")

        // the strike learned after the slices that answer it (the UI reads strikes at 30 Hz)
        var late = SoundCheck()
        late.audio(input(from: 29.9, seconds: 0.2, level: hit(at: 0.112)))
        late.evaluate(now: 30.1)
        late.strike(1, at: 30)
        late.audio(input(from: 30.1, seconds: 0.3, level: { _ in quiet }))
        late.evaluate(now: 30.4)
        check.eq(late.quadrants[1].heard, 1, "late strike: still matched")
        check.eq(late.strays, 0, "late strike: no stray")

        // below the threshold: a faint click is not a sound
        var faint = SoundCheck()
        faint.strike(0, at: 40)
        faint.audio(input(from: 39.9, seconds: 0.5, level: hit(at: 0.11, peak: 0.003)))   // ≈ -50 dB
        faint.evaluate(now: 40.5)
        check.eq(faint.quadrants[0].silent, 1, "threshold: -50 dB under -45 dB reads silent")

        // a sound nobody struck is a stray; a second hit over a ringing tail is a new sound
        var stray = SoundCheck()
        stray.audio(input(from: 50, seconds: 0.6, level: hit(at: 0.1)))
        stray.evaluate(now: 50.6)
        check.eq(stray.strays, 1, "stray: counted once (one attack, many slices)")
        var roll = SoundCheck()
        roll.strike(3, at: 60)
        roll.strike(3, at: 60.12)
        let two = { (t: Double) -> Float in max(hit(at: 0.005)(t), hit(at: 0.126)(t)) }
        roll.audio(input(from: 60, seconds: 0.6, level: two))
        roll.evaluate(now: 60.6)
        check.eq(roll.quadrants[3].heard, 2, "retrigger: both strikes heard")
        check.eq(roll.strays, 0, "retrigger: no stray")

        // reset clears tallies and the log
        roll.reset()
        check.eq(roll.quadrants[3], QuadrantSoundStats(), "reset: tallies cleared")
        check.eq(roll.log.count, 0, "reset: log cleared")
        check.eq(SoundCheck.decibels(0), SoundCheck.floorDb, "decibels: silence = floor")
        check.ok(abs(SoundCheck.decibels(1)) < 1e-9, "decibels: full scale = 0")
    }
}
