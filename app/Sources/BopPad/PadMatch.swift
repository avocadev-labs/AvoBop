/// Keeping AVO BOP and the pad in agreement (D11): FOLLOW PAD reads the pad's edit buffer into the preset's input
/// side; WRITE TO PAD (the Max device's MATCH PAD TO AVO) makes the pad send what the preset expects.
enum PadMatch {
    /// The preset with its input profile, quadrant channels and note filters taken from what the pad sends
    /// (panel.js padFollow). Instruments and slots stay.
    static func follow(_ fields: [Int], _ preset: Preset) -> Preset {
        let got = PadFields.toInput(fields)
        var p = preset
        for source in InputProfile.sources { p.global.input[source] = got.input[source] ?? InputSpec(type: .none, cc: 0) }
        for q in 0..<4 {
            p.quadrants[q].channel = got.channels[q]
            p.quadrants[q].note = got.notes[q]
        }
        return p
    }

    /// Expression sources some enabled slot uses; a pressure roll (D16) uses pressure.
    static func usedSources(_ preset: Preset) -> [ModSource] {
        var used = Set(preset.quadrants.flatMap { $0.mods.filter(\.enabled).map(\.source) })
        if preset.target == .rytm && preset.quadrants.contains(where: \.roll) { used.insert(.pressure) }
        return InputProfile.sources.filter(used.contains)
    }

    /// Used sources the input profile does not read (the pad was told to send nothing for them).
    static func missingSources(_ preset: Preset) -> [ModSource] {
        usedSources(preset).filter { preset.global.input[$0].type == .none }
    }

    /// The input profile WRITE TO PAD asks for: as the preset reads it, plus the default CC (20–23) for every used
    /// source the pad currently does not send, so writing never silences a mapping row.
    static func inputToWrite(_ preset: Preset) -> InputProfile {
        var input = preset.global.input
        for source in missingSources(preset) {
            input[source] = InputSpec(type: .cc, cc: MappingConstants.inputCCs[source] ?? 20)
        }
        return input
    }

    /// The pad fields that make the pad send what the preset expects (boppad.js padFromInput).
    static func fieldsToWrite(_ fields: [Int], _ preset: Preset) -> [Int] {
        PadFields.fromInput(fields, channels: preset.quadrants.map(\.channel), notes: preset.quadrants.map(\.note),
                            input: inputToWrite(preset))
    }
}
