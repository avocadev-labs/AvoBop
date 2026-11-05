/// The fixed numbers of the mapping contract (docs/MAPPING.md, m4l/js/core.js). One place, shared by model and engine.
enum MappingConstants {
    static let presetFormat = "avobop.preset"
    static let presetVersion = 3            // 3 added `target`; 2 moved mappings into the quadrants
    static let rytmTracks = ["BD", "SD", "RS", "CP", "BT", "LT", "MT", "HT", "CH", "OH", "CY", "CB"]
    static let quadrantLetters = ["A", "B", "C", "D"]
    static let defaultQuadInstruments = [0, 1, 8, 9]   // A BD, B SD, C CH, D OH
    static let slotsPerQuadrant = 4
    static let chromaticLow = 12, chromaticHigh = 59  // Rytm manual 8.6: notes 12–59 play the active track
    static let smoothStepMs = 10.0          // smoothing is defined per 10 ms step, whatever the tick rate
    static let autoNote = -1                // triggerNote −1 = the assigned instrument's own track note
    static let maxValue14 = 16383
    static let presetNameLength = 32
    static let inputCCs: [ModSource: Int] = [.pressure: 20, .radius: 21, .initialRadius: 22, .relativeRadius: 23]
    /// Written as `profile.version`: bump when a target's parameter or action table changes meaning.
    static let profileVersion = 1
    static let labelLength = 24
    static let hardwareSlots = 1...4
    /// The order the performer plays the quadrants in (user request 2026-11-05): C, D, A, B.
    static let performanceOrder = [2, 3, 0, 1]
}

extension TargetID {
    /// The hardware a target drives, written as the preset's `profile.device`.
    static func deviceName(_ id: TargetID) -> String {
        switch id {
        case .rytm: return "Elektron Analog Rytm MKII"
        case .dthing: return "Serendipity D-Thing (Moog DFAM)"
        }
    }
}

/// What a preset's quadrants can play and how (core.js TARGETS).
struct TargetInfo {
    let id: TargetID
    let label: String
    let db: ParamDB
    let instruments: [String]
    let notes: [Int]
    let quadInstruments: [Int]
    let chromatic: Bool

    /// The target description for a preset target.
    /// - Parameters:
    ///   - id: rytm or dthing
    ///   - catalog: the parameter databases
    static func of(_ id: TargetID, _ catalog: ParamCatalog) -> TargetInfo {
        switch id {
        case .rytm:
            return TargetInfo(id: .rytm, label: "Rytm", db: catalog.rytm, instruments: MappingConstants.rytmTracks,
                              notes: Array(0..<12), quadInstruments: MappingConstants.defaultQuadInstruments, chromatic: true)
        case .dthing:
            return TargetInfo(id: .dthing, label: "D-Thing", db: catalog.dthing, instruments: catalog.dthing.steps ?? [],
                              notes: catalog.dthing.stepNotes ?? [], quadInstruments: [0, 1, 2, 3], chromatic: false)
        }
    }

    /// True when the parameter belongs to this target's database.
    func has(_ paramId: String) -> Bool { db.params.contains { $0.id == paramId } }

    /// The hit actions of this target (empty for the Rytm: every hit plays its track).
    var actions: [DeviceAction] { db.actions ?? [] }

    /// A quadrant's action; "" means the target's plain trigger.
    func action(_ id: String) -> DeviceAction? { actions.first { $0.id == (id.isEmpty ? "trigger" : id) } }
}
