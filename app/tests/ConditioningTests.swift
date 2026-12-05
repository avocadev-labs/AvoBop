import Foundation

/// Calibration, curve, dead zone and the 1€ filter (D19).
enum ConditioningTests {
    static func run(_ check: Check) {
        var c = Calibration()
        check.eq(ResponseShape.apply(0.5, c), 0.5, "default is linear 0-1")
        c.floor = 0.1; c.ceiling = 0.6
        check.eq(ResponseShape.apply(0.6, c), 1, "ceiling reads as full")
        check.eq(ResponseShape.apply(0.05, c), 0, "below floor reads as 0")
        c.deadZone = 0.2
        check.eq(ResponseShape.apply(0.2, c), 0, "inside the dead zone reads as 0")
        check.ok(ResponseShape.apply(0.21, c) < 0.05, "just past the dead zone starts near 0 (no jump)")
        c = Calibration(); c.curve = 2
        check.eq(ResponseShape.apply(0.5, c), 0.25, "curve 2 = squared")

        // a steady 0.5 with ±2 LSB noise every 4 ms: smoothing must cut the jitter
        var f = OneEuroFilter()
        let s = Smoothing()
        var noisy: [Double] = [], smooth: [Double] = []
        for i in 0..<500 {
            let x = 0.5 + Double([-2, 1, 2, -1, 0][i % 5]) / 127
            noisy.append(x)
            smooth.append(f.filter(x, at: Double(i) * 0.004, s))
        }
        let spread = { (v: [Double]) in v.suffix(250).max()! - v.suffix(250).min()! }
        check.ok(spread(smooth) < spread(noisy) / 3, "hold jitter cut to under a third")
        // a fast step 0 → 1: within 12 ms the output must be most of the way there
        f.reset()
        _ = f.filter(0, at: 0, s)
        var y = 0.0
        for i in 1...3 { y = f.filter(1, at: Double(i) * 0.004, s) }
        check.ok(y > 0.6, "fast step: >60% after 12 ms (got \(y))")
        f.reset()
        check.eq(f.filter(0.8, at: 9, s), 0.8, "after reset the first sample passes as is")
        var off = OneEuroFilter()
        _ = off.filter(0.1, at: 0, .off)
        check.eq(off.filter(0.9, at: 0.004, .off), 0.9, "smoothing off passes through")

        var stream = StreamConditioner()
        stream.feed(0.7, at: 1, Calibration())
        check.eq(stream.current, ConditionedValue(raw: 0.7, value: 0.7, at: 1), "raw and processed kept side by side")
    }
}
