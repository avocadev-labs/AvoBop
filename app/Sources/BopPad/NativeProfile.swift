/// The AVO BOP Native Expression Profile (D18): the pad sends every sensor stream it has, raw and linear, on one
/// channel per quadrant, and AVO BOP does all musical interpretation. Written to the edit buffer only.
///
/// Per quadrant q (channel q+1): modline 1 = its note with linear velocity; modlines 2–5 = pressure / radius /
/// initial radius / relative radius on CC 20–23 (the app's default input profile); modline 6 = Pitch Bend from one
/// chosen source, to measure whether the 14-bit message carries more sensor resolution than the CC.
enum NativeProfile {
    static let name = "AVO NATIVE"
    static let channels = [1, 2, 3, 4]
    /// Modline 6 index (0-based) carries the Pitch Bend comparison stream.
    static let pitchBendModline = 5
    /// Sources the Pitch Bend line may carry (one per channel: a channel has a single Pitch Bend).
    static let pitchBendSources: [ModSource] = [.pressure, .radius, .initialRadius, .relativeRadius]

    /// The edit-buffer fields of the profile, built on the pad's current fields so sensitivity, density, gain and
    /// unknown bytes stay as the user set them.
    /// - Parameters:
    ///   - fields: the pad's current 448 fields
    ///   - pitchBend: the source modline 6 sends as Pitch Bend
    /// - Returns: the profile's fields
    static func fields(_ fields: [Int], pitchBend: ModSource = .pressure) -> [Int] {
        let none = Array(repeating: -1, count: 4)
        var f = PadFields.fromInput(fields, channels: channels, notes: none, input: InputProfile())
        for q in 0..<4 {
            linear(&f, q, 0, min: 1)   // velocity 1–127: a note-on of 0 would be a note-off
            let m = pitchBendModline
            f[PadFields.mod(q, m, .type)] = PadFields.TypeCode.pitchbend
            f[PadFields.mod(q, m, .source)] = PadFields.sourceCodes[pitchBend] ?? -1
            linear(&f, q, m, min: 0)
        }
        return PadFields.withName(f, name)
    }

    /// True when the fields send what the profile sends (whatever modline 6's source).
    static func isApplied(_ fields: [Int]) -> Bool {
        let source = PadFields.modSource(fields, 0, pitchBendModline).source
        guard pitchBendSources.contains(source) else { return false }
        return PadFields.diff(fields, NativeProfile.fields(fields, pitchBend: source)).isEmpty
    }

    /// Unity gain, no offset, linear curve, full range.
    private static func linear(_ f: inout [Int], _ q: Int, _ m: Int, min: Int) {
        f[PadFields.mod(q, m, .gainMsb)] = 0
        f[PadFields.mod(q, m, .gainLsb)] = 100
        f[PadFields.mod(q, m, .min)] = min
        f[PadFields.mod(q, m, .max)] = 127
        f[PadFields.mod(q, m, .offset)] = 0
        f[PadFields.mod(q, m, .curve)] = 0
    }
}
