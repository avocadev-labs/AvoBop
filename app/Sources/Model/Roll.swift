/// The note value a pressure roll repeats at, against the preset's tempo.
enum RollDivision: String, CaseIterable {
    case eighth = "1/8", sixteenth = "1/16", sixteenthTriplet = "1/16T", thirtySecond = "1/32"

    /// Repeats per quarter-note beat.
    var perBeat: Double {
        switch self {
        case .eighth: return 2
        case .sixteenth: return 4
        case .sixteenthTriplet: return 6
        case .thirtySecond: return 8
        }
    }

    /// Milliseconds between repeats at a tempo.
    func intervalMs(_ tempo: Double) -> Double { 60_000 / max(tempo, 1) / perBeat }
}

/// Pressure roll of one quadrant: while the pad is held and pressed past `threshold`, its sound repeats at
/// `division`. Only after `holdMs`, so a hard tap (whose pressure spikes too) stays one hit.
struct RollSettings: Equatable {
    var enabled = false
    /// Pressure 0–1 that starts the roll.
    var threshold = 0.45
    /// How long a hit must be held before pressure may roll.
    var holdMs = 150
    var division = RollDivision.thirtySecond
    /// Roll velocity follows pressure (else every repeat uses the strike's velocity).
    var followPressure = true
}

/// The ranges the editor and the validator share.
enum RollLimits {
    static let threshold = 0.05...0.95
    static let holdMs = 40...600
    static let tempo = 40.0...300.0
    static let defaultTempo = 120.0
    /// The roll stops once pressure falls this far below the threshold (no flutter around it).
    static let hysteresis = 0.08
    /// Lowest velocity a pressure-following repeat plays at.
    static let minVelocity = 20
}
