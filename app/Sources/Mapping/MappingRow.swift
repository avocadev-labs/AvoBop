/// Identifies one row of the mapping list: a quadrant's trigger (slot nil) or one of its modulation slots.
struct RowID: Hashable {
    let quadrant: Int
    let slot: Int?
}

/// One line of the mapping list, "BopPad element → Rytm destination", already resolved to the exact message.
struct MappingRow: Identifiable, Equatable {
    let id: RowID
    /// The BopPad gesture: velocity for a trigger row.
    let element: ModSource
    /// "CP", "FX", "PERF", … (what receives the message).
    let track: String
    /// Section tag: "TRIG", "FLTR", "AMP", …
    let section: String
    /// Human parameter name: "trig", "Cutoff", "LEV (Synth 1)", …
    let parameter: String
    /// The exact message: "note 3", "CC74", "CC109+118", "NRPN 1:4".
    let message: String
    /// Output channel 1–16; 0 = OFF (nothing is sent).
    let channel: Int
    /// The parameter's value range (0…127 for a trigger's velocity).
    let range: ClosedRange<Int>

    var quadrant: Int { id.quadrant }
    var isTrigger: Bool { id.slot == nil }
}

/// Labels for the mapping list. Category → section tags follow the Rytm's own page names.
enum RowLabels {
    static let sections: [String: String] = [
        "Synth": "SYN", "Sample": "SMPL", "Filter": "FLTR", "Amp": "AMP", "LFO": "LFO", "FX Send": "SEND",
        "Track": "TRK", "FX Delay": "DLY", "FX Reverb": "REV", "FX Dist": "DIST", "FX Comp": "COMP",
        "Performance": "PERF", "Sequencer": "SEQ",
    ]

    /// What the pad does, in the words of the mapping list.
    static func element(_ source: ModSource) -> String {
        switch source {
        case .velocity: return "hit (vel)"
        case .pressure: return "pressure"
        case .radius: return "radius"
        case .initialRadius: return "initial radius"
        case .relativeRadius: return "relative radius"
        case .off: return "off"
        }
    }

    /// The sources a mapping row can use, in menu order.
    static let elements: [ModSource] = [.velocity, .pressure, .radius, .initialRadius, .relativeRadius]

    static func section(_ category: String) -> String { sections[category] ?? String(category.prefix(4)).uppercased() }

    /// A parameter's name without the section it already sits in ("Filter Cutoff" in FLTR → "Cutoff").
    static func shortName(_ name: String, category: String) -> String {
        for word in category.split(separator: " ") where word != "FX" {
            let prefix = word + " "
            guard name.hasPrefix(prefix) else { continue }
            let rest = String(name.dropFirst(prefix.count))
            if !rest.allSatisfy(\.isNumber) { return rest }
        }
        return name
    }

    /// The wire message of an encoding: "CC74", "CC109+118", "NRPN 1:4".
    static func message(_ encoding: ParamEncoding) -> String {
        switch encoding.type {
        case .cc, .band: return "CC\(encoding.cc)"
        case .cc14: return "CC\(encoding.cc)+\(encoding.ccLsb ?? 0)"
        case .nrpn14:
            let n = encoding.nrpn ?? [0, 0]
            return "NRPN \(n[0]):\(n[1])"
        }
    }

    static func channel(_ ch: Int) -> String { ch < 1 ? "OFF" : "ch\(ch)" }
}
