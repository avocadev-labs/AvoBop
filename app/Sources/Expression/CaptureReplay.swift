import Foundation

/// Runs a capture (`--native capture` TSV: `arrival_ns<TAB>hex bytes`) through ExpressionInput, so gesture
/// thresholds are judged on real pad data. One line per touch: what was recognised.
enum CaptureReplay {
    struct Touch: Equatable {
        let quadrant: Int
        let start: Double
        var end: Double
        let velocity: Double
        var peakPressure = 0.0
        var maxDisplacement = 0.0
        var releaseSpeed = 0.0
        var gestures: Set<GestureKind> = [.strike]
    }

    /// - Parameters:
    ///   - text: the capture file's contents
    ///   - settings: per-quadrant settings to judge with
    /// - Returns: every touch in time order
    static func touches(_ text: String, settings: [ExpressionInput.QuadrantSettings]) -> [Touch] {
        var input = ExpressionInput()
        input.settings = settings
        var open: [Int: Int] = [:]
        var out: [Touch] = []
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t")
            guard parts.count == 2, let ns = Double(parts[0]) else { continue }
            let bytes = parts[1].split(separator: " ").compactMap { UInt8($0, radix: 16) }
            let t = ns / 1e9
            let (q, events) = input.receive(bytes, at: t)
            guard let q else { continue }
            let state = input.quadrants[q].detector.state
            for e in events where e.kind == .strike {
                open[q] = out.count
                out.append(Touch(quadrant: q, start: t, end: t, velocity: e.strength))
            }
            guard let i = open[q] else { continue }
            out[i].end = t
            out[i].peakPressure = max(out[i].peakPressure, state.pressure)
            out[i].maxDisplacement = max(out[i].maxDisplacement, abs(state.displacement))
            out[i].gestures.formUnion(state.active)
            out[i].gestures.formUnion(events.map(\.kind))
            if events.contains(where: { $0.kind == .release }) {
                out[i].releaseSpeed = state.releaseSpeed
                open[q] = nil
            }
        }
        return out
    }

    /// Gesture → number of touches it was seen in, per quadrant.
    static func counts(_ touches: [Touch]) -> [[GestureKind: Int]] {
        var c = Array(repeating: [GestureKind: Int](), count: 4)
        for t in touches { for g in t.gestures { c[t.quadrant][g, default: 0] += 1 } }
        return c
    }
}
