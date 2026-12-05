import Foundation

/// Where a parameter's messages go: the instrument's track channel, the FX or PERF channel, or a one-channel unit.
enum ParamScope: String, Decodable {
    case track, fx, perf, unit
}

/// How a value goes on the wire (docs/MAPPING.md "Encodings").
struct ParamEncoding: Decodable, Equatable {
    enum Kind: String, Decodable { case cc, cc14, band, nrpn14 }
    let type: Kind
    let cc: Int
    let ccLsb: Int?
    let nrpn: [Int]?
    let step: Int?
}

/// What a synth slot means on one Rytm machine: its label and whether it is 14-bit (NRPN).
struct MachineSlot: Decodable, Equatable {
    let label: String
    let fine: Bool
}

/// One destination from `shared/params/*.json`.
struct Param: Decodable, Equatable {
    let id: String
    let name: String
    let short: String
    let category: String
    let scope: ParamScope
    let encoding: ParamEncoding
    let range: [Int]
    let machines: [String: MachineSlot]?
    let options: [String]?
    let labels: [String]?

    var low: Int { range.first ?? 0 }
    var high: Int { range.count > 1 ? range[1] : 127 }
}

/// The message a device action sends (dthing_params.json `actionsAbout`).
enum ActionKind: String, Decodable {
    case step, next, start, `continue`, stop, fill
}

/// What a hit can do on a device besides playing a note: a supported action has a `kind`; one without is a function
/// the hardware has no MIDI path to, shown as unavailable with the reason and a suggested implementation.
struct DeviceAction: Decodable, Equatable {
    let id: String
    let name: String
    let kind: ActionKind?
    let needs: String?
    let reason: String?
    let suggest: String?

    var isAvailable: Bool { kind != nil }
}

/// A parameter database file (`rytm_params.json` or `dthing_params.json`).
struct ParamDB: Decodable {
    let params: [Param]
    let trackMachines: [String: [String]]
    let steps: [String]?
    let stepNotes: [Int]?
    let actions: [DeviceAction]?
}

/// Both targets' databases plus a lookup by id (ids are unique across targets).
struct ParamCatalog {
    let rytm: ParamDB
    let dthing: ParamDB
    let byId: [String: Param]

    /// No parameters at all (only a placeholder before the real catalog is loaded).
    static let empty = ParamCatalog(rytm: ParamDB(params: [], trackMachines: [:], steps: nil, stepNotes: nil, actions: nil),
                                    dthing: ParamDB(params: [], trackMachines: [:], steps: nil, stepNotes: nil, actions: nil))

    init(rytm: ParamDB, dthing: ParamDB) {
        self.rytm = rytm
        self.dthing = dthing
        var all: [String: Param] = [:]
        for p in rytm.params + dthing.params { all[p.id] = p }
        byId = all
    }

    /// Loads `rytm_params.json` and `dthing_params.json` from a directory.
    /// - Parameter directory: the app bundle's Resources, or `shared/params` in the repo
    /// - Returns: the catalog; throws when a file is missing or malformed
    static func load(from directory: URL) throws -> ParamCatalog {
        let decoder = JSONDecoder()
        let rytm = try decoder.decode(ParamDB.self, from: Data(contentsOf: directory.appendingPathComponent("rytm_params.json")))
        let dthing = try decoder.decode(ParamDB.self, from: Data(contentsOf: directory.appendingPathComponent("dthing_params.json")))
        return ParamCatalog(rytm: rytm, dthing: dthing)
    }
}
