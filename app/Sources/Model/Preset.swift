import Foundation

/// A BopPad gesture that drives a modulation slot (core.js SOURCES).
enum ModSource: String, CaseIterable {
    case off, velocity, pressure, radius, initialRadius, relativeRadius
}

/// Response curve applied to a source before gain/offset.
enum Curve: String, CaseIterable { case linear, exp, log, scurve }

/// What a slot sends when its quadrant's last held note ends.
enum ReleaseMode: String, CaseIterable { case hold, base, original }

/// The message kind a BopPad modline is read as (AVO BOP input profile).
enum InputType: String, CaseIterable { case cc, chanpressure, polypressure, pitchbend, none }

enum TriggerMode: String, CaseIterable { case normal, chromatic }
enum ChannelRoute: String, CaseIterable { case auto, track }
enum OutputMode: String, CaseIterable { case direct, split }

/// What the quadrants play (preset `target`).
enum TargetID: String, CaseIterable { case rytm, dthing }

/// One modulation slot of a quadrant (docs/MAPPING.md `mods[i]`).
struct ModSlot: Equatable {
    var enabled = false
    var source = ModSource.off
    var dest = ""
    var min = 0
    var max = 127
    var gain = 1.0
    var offset = 0.0
    var curve = Curve.linear
    var invert = false
    var smoothing = 0.0
    var channel = 0
    var release = ReleaseMode.hold
    var base = 64
    var original: Int? = nil
}

/// How one expression source arrives from the pad.
struct InputSpec: Equatable {
    var type: InputType
    var cc: Int
}

/// The four expression sources the pad can send, as AVO BOP reads them.
struct InputProfile: Equatable {
    static let sources: [ModSource] = [.pressure, .radius, .initialRadius, .relativeRadius]

    var pressure = InputSpec(type: .cc, cc: 20)
    var radius = InputSpec(type: .cc, cc: 21)
    var initialRadius = InputSpec(type: .cc, cc: 22)
    var relativeRadius = InputSpec(type: .cc, cc: 23)
    var acceptChannelPressure = true
    var acceptPolyPressure = true

    /// The spec of an expression source (velocity/off have none: they come from notes).
    subscript(source: ModSource) -> InputSpec {
        get {
            switch source {
            case .pressure: return pressure
            case .radius: return radius
            case .initialRadius: return initialRadius
            case .relativeRadius: return relativeRadius
            case .off, .velocity: return InputSpec(type: .none, cc: 0)
            }
        }
        set {
            switch source {
            case .pressure: pressure = newValue
            case .radius: radius = newValue
            case .initialRadius: initialRadius = newValue
            case .relativeRadius: relativeRadius = newValue
            case .off, .velocity: break
            }
        }
    }
}

/// Channels and routing shared by all quadrants (docs/MAPPING.md `global`).
struct GlobalSettings: Equatable {
    var outputMode = OutputMode.direct
    var autoChannel = 14
    var fxChannel = 13
    var perfChannel = 15
    var trackChannels = Array(1...12)
    var normalTriggerChannel = ChannelRoute.auto
    var chromaticChannel = ChannelRoute.auto
    var input = InputProfile()
}

/// A Rytm track (or D-Thing step) and the machine loaded on it.
struct Instrument: Equatable {
    var id: String
    var machine = ""
}

/// One of the BopPad's physical quadrants A–D: what it listens to, what it plays, its four slots.
struct Quadrant: Equatable {
    var id: String
    var channel: Int
    var note = -1
    var instrument: Int
    var triggerMode = TriggerMode.normal
    var triggerNote = -1
    var chromaticNote = 36
    var mods: [ModSlot]
    /// The function the performer calls this quadrant ("Accent", "Fill"); "" = the instrument's name.
    var label = ""
    /// D-Thing: the id of the hit's action in dthing_params.json `actions`; "" = play the step (trigger).
    var action = ""
    /// Pressure roll (D16): holding the pad with pressure repeats the hit on the tempo grid. Off = plain hits.
    var roll = false
    /// Smoothed pressure 0–1 that starts this quadrant's roll (TRIGGER, user request 2026-11-24).
    var rollThreshold = AppConstants.Roll.startPressure
    /// How long a hit must stay held before pressure may roll, so a hard short tap stays one hit.
    var rollHoldMs = Quadrant.defaultRollHoldMs

    static let defaultRollHoldMs = Int((AppConstants.Roll.armSeconds * 1000).rounded())
}

/// An AVO BOP preset, version 3 (`*.avobop.json`). `id`, `destination` and `hardwareSlot` are optional additions
/// (D14): older files read with their defaults and the Max device ignores them.
struct Preset: Equatable {
    var target = TargetID.rytm
    var name = "Default"
    var selected = 0
    var global = GlobalSettings()
    var instruments: [Instrument]
    var quadrants: [Quadrant]
    /// Stable identity ("ar1" for a built-in, a UUID for a user preset); "" = a file from before D14.
    var id = ""
    /// The MIDI destination this preset sends to; "" = automatic for its target.
    var destination = ""
    /// The BopPad slot 1–4 this preset expects the pad on (selected by Program Change on SWITCH); 0 = leave the pad.
    var hardwareSlot = 0
    /// BPM of the kit's roll grid (the PLAYING top bar); files without one keep the D16 tempo.
    var tempo = AppConstants.Roll.bpm
}
