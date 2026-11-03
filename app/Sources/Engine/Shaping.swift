import Foundation

/// The modulation value chain (docs/MAPPING.md "Modulation value").
enum Shaping {
    /// exp x², log √x, scurve 3x²−2x³, linear x.
    static func curve(_ x: Double, _ curve: Curve) -> Double {
        switch curve {
        case .exp: return x * x
        case .log: return x.squareRoot()
        case .scurve: return x * x * (3 - 2 * x)
        case .linear: return x
        }
    }

    /// Source value (0–1) → parameter value: invert, curve, gain/offset, macro depth and window, then min…max.
    /// - Parameters:
    ///   - slot: the modulation slot
    ///   - macro: the slot's performance macro
    ///   - x: source value 0–1
    /// - Returns: integer value inside min…max
    static func value(_ slot: ModSlot, _ macro: Macro, _ x: Double) -> Int {
        var v = clamp(x, 0, 1)
        if slot.invert { v = 1 - v }
        v = curve(v, slot.curve)
        v = clamp(v * slot.gain + slot.offset, 0, 1)
        v *= macro.depth
        v = macro.lo + v * (macro.hi - macro.lo)
        return jsRound(Double(slot.min) + v * Double(slot.max - slot.min))
    }

    /// JavaScript Math.round: halves round towards +∞.
    static func jsRound(_ x: Double) -> Int { Int((x + 0.5).rounded(.down)) }
}
