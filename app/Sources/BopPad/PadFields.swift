/// A BopPad preset as its 448 raw one-byte fields (docs/BOPPAD_PROTOCOL.md §4), kept raw so bytes AVO BOP does not
/// show survive a round trip (D11). Field addressing and the translation to and from AVO BOP's input profile.
enum PadFields {
    static let quadBase = 16, quadSize = 104, modlineBase = 32, modlineSize = 12, nameBase = 432, nameLength = 16
    static let notesPerQuadrant = 6, modlines = 6

    /// Per-quadrant field offsets from the quadrant base.
    enum QuadField: Int { case onAmp = 0, offAmp = 1, deltaAmp = 4, density = 6, gain = 8, channel = 9, bank = 10,
                               program = 11, fullVolume = 12, velocityOverride = 13, note = 26 }
    /// Per-modline field offsets from the modline base.
    enum ModField: Int { case type = 0, gainMsb = 1, gainLsb = 2, max = 3, min = 4, offset = 5, source = 6, curve = 7 }

    /// Modline message type codes; 0–127 = that CC number.
    enum TypeCode { static let note = -5, off = -1, chanpressure = -2, polypressure = -3, pitchbend = -4 }
    /// Modline source codes (odd = the same source inverted).
    static let sourceCodes: [ModSource: Int] = [.off: -1, .velocity: 0, .pressure: 2, .initialRadius: 4, .radius: 6,
                                                .relativeRadius: 8]

    static func quad(_ q: Int, _ f: QuadField) -> Int { quadBase + quadSize * q + f.rawValue }
    static func note(_ q: Int, _ n: Int) -> Int { quadBase + quadSize * q + QuadField.note.rawValue + n }
    static func mod(_ q: Int, _ m: Int, _ f: ModField) -> Int { quadBase + quadSize * q + modlineBase + modlineSize * m + f.rawValue }

    /// Field values as the device stores them: int8, except the gain fields, which are uint8.
    static func isUnsigned(_ index: Int) -> Bool {
        guard index >= quadBase, index < nameBase else { return false }
        let rel = (index - quadBase) % quadSize
        if rel == QuadField.gain.rawValue { return true }
        guard rel >= modlineBase else { return false }
        let m = (rel - modlineBase) % modlineSize
        return m == ModField.gainMsb.rawValue || m == ModField.gainLsb.rawValue
    }

    static func signed(_ index: Int, _ byte: UInt8) -> Int {
        let v = Int(byte)
        return !isUnsigned(index) && v > 127 ? v - 256 : v
    }

    /// The BopPad Editor's template for a new preset: plays nothing until notes are set.
    /// - Parameter slot: preset_num, 0 = edit buffer
    static func template(slot: Int = 0) -> [Int] {
        var f = [slot, 3, 0, 0, 16, -1, -1, 50, -1, 1, -1, -1, -1, -1, -1, -1]
        for q in 0..<4 {
            f += [6, 4, 0, 10, q == 0 ? 6 : 8, 4, 11, 5, 100, q, -1, -1, -1, -1]
            f += Array(repeating: -1, count: 12 + notesPerQuadrant)
            for m in 0..<modlines { f += [m == 0 ? TypeCode.note : TypeCode.off, 0, 100, 127, 1, 0, -1, 0, -1, -1, -1, -1] }
        }
        return f + Array(repeating: 0, count: nameLength)
    }

    // MARK: reading

    /// A modline's message: "cc" with its number, or one of note/off/chanpressure/polypressure/pitchbend.
    static func modType(_ fields: [Int], _ q: Int, _ m: Int) -> (type: String, cc: Int) {
        let code = fields[mod(q, m, .type)]
        if code >= 0 { return ("cc", code) }
        switch code {
        case TypeCode.note: return ("note", -1)
        case TypeCode.chanpressure: return ("chanpressure", -1)
        case TypeCode.polypressure: return ("polypressure", -1)
        case TypeCode.pitchbend: return ("pitchbend", -1)
        default: return ("off", -1)
        }
    }

    /// A modline's source and whether it is inverted.
    static func modSource(_ fields: [Int], _ q: Int, _ m: Int) -> (source: ModSource, invert: Bool) {
        let code = fields[mod(q, m, .source)]
        guard code >= 0 else { return (.off, false) }
        let base = code - (code & 1)
        let source = sourceCodes.first { $0.value == base }?.key ?? .off
        return (source, source != .off && code & 1 == 1)
    }

    /// The preset's name (ASCII, 16 characters at most).
    static func name(_ fields: [Int]) -> String {
        String(String.UnicodeScalarView((0..<nameLength).compactMap { i -> Unicode.Scalar? in
            let c = fields[nameBase + i]
            return c > 31 && c < 127 ? Unicode.Scalar(UInt8(c)) : nil
        }))
    }

    /// The fields with a new name (ASCII printable, cut to 16 characters, the rest zero).
    static func withName(_ fields: [Int], _ name: String) -> [Int] {
        var f = fields
        let chars = name.unicodeScalars.filter { $0.value > 31 && $0.value < 127 }.prefix(nameLength).map { Int($0.value) }
        for i in 0..<nameLength { f[nameBase + i] = i < chars.count ? chars[i] : 0 }
        return f
    }

    // MARK: AVO BOP input profile

    /// What a pad preset sends, as AVO BOP reads it (boppad.js padToInput): per source the first modline carrying it
    /// (quadrant A first), each quadrant's channel, and a note filter for quadrants sharing a channel.
    static func toInput(_ fields: [Int]) -> (input: [ModSource: InputSpec], channels: [Int], notes: [Int]) {
        var input: [ModSource: InputSpec] = [:]
        for s in InputProfile.sources { input[s] = InputSpec(type: .none, cc: 0) }
        var channels: [Int] = []
        for q in 0..<4 {
            channels.append(fields[quad(q, .channel)] + 1)
            for m in 1..<modlines {
                let src = modSource(fields, q, m).source, msg = modType(fields, q, m)
                guard input[src]?.type == InputType.none, msg.type != "off", msg.type != "note",
                      let type = InputType(rawValue: msg.type) else { continue }
                input[src] = InputSpec(type: type, cc: type == .cc ? msg.cc : 0)
            }
        }
        let notes = (0..<4).map { q in
            (0..<4).contains { $0 != q && channels[$0] == channels[q] } ? fields[note(q, 0)] : -1
        }
        return (input, channels, notes)
    }

    /// Writes AVO BOP's expectations into a pad preset (MATCH PAD TO AVO, boppad.js padFromInput): each quadrant on
    /// its listening channel, modline 1 = a note with velocity (the note filter, else its own note, else C3+q), and
    /// modlines 2–5 send pressure / radius / initial / relative radius as the input profile reads them. Modline 6,
    /// sensitivity, gain, density and the name stay.
    static func fromInput(_ fields: [Int], channels: [Int], notes: [Int], input: InputProfile) -> [Int] {
        var f = fields
        for q in 0..<4 {
            var n = notes[q]
            if n < 0 { n = f[note(q, 0)] >= 0 ? f[note(q, 0)] : 48 + q }
            f[quad(q, .channel)] = channels[q] - 1
            f[note(q, 0)] = n
            f[mod(q, 0, .type)] = TypeCode.note
            f[mod(q, 0, .source)] = sourceCodes[.velocity] ?? 0
            for (i, source) in InputProfile.sources.enumerated() {
                let spec = input[source], m = i + 1
                if spec.type == .none { f[mod(q, m, .type)] = TypeCode.off; f[mod(q, m, .source)] = -1; continue }
                f[mod(q, m, .type)] = typeCode(spec)
                f[mod(q, m, .source)] = sourceCodes[source] ?? -1
                f[mod(q, m, .gainMsb)] = 0
                f[mod(q, m, .gainLsb)] = 100
                f[mod(q, m, .min)] = 0
                f[mod(q, m, .max)] = 127
                f[mod(q, m, .offset)] = 0
                f[mod(q, m, .curve)] = 0
            }
        }
        return f
    }

    private static func typeCode(_ spec: InputSpec) -> Int {
        switch spec.type {
        case .cc: return spec.cc
        case .chanpressure: return TypeCode.chanpressure
        case .polypressure: return TypeCode.polypressure
        case .pitchbend: return TypeCode.pitchbend
        case .none: return TypeCode.off
        }
    }

    /// Field indices whose values differ (preset_num excluded): the live edits that turn a into b.
    static func diff(_ a: [Int], _ b: [Int]) -> [(index: Int, value: Int)] {
        (1..<PadSysex.fieldCount).compactMap { a[$0] != b[$0] ? ($0, b[$0]) : nil }
    }
}
