/// The documented defaults (core.js defaultSlot / defaultQuadrant / defaultPreset).
enum PresetDefaults {
    /// A slot; enabled only when it has both a source and a destination.
    static func slot(_ source: ModSource = .off, _ dest: String = "") -> ModSlot {
        ModSlot(enabled: source != .off && !dest.isEmpty, source: source, dest: dest)
    }

    /// Rytm: pressure/radius/velocity on the filter and decay. D-Thing: none, so a fresh BOP mode only plays steps.
    static func mods(_ target: TargetID) -> [ModSlot] {
        if target == .dthing { return [slot(), slot(), slot(), slot()] }
        return [slot(.pressure, "filter.cutoff"), slot(.radius, "filter.resonance"), slot(.velocity, "amp.decay"), slot()]
    }

    /// Quadrant q listens on channel q+1 (the BopPad Editor's template) to any note.
    static func quadrant(_ target: TargetInfo, _ q: Int) -> Quadrant {
        Quadrant(id: MappingConstants.quadrantLetters[q], channel: q + 1, instrument: target.quadInstruments[q],
                 mods: mods(target.id))
    }

    /// A complete preset with the documented defaults (AUTO 14, FX 13, PERF 15, tracks 1–12; D-Thing AUTO 1).
    static func preset(_ target: TargetInfo) -> Preset {
        var global = GlobalSettings()
        if target.id == .dthing { global.autoChannel = 1 }
        return Preset(target: target.id, global: global,
                      instruments: target.instruments.map { Instrument(id: $0) },
                      quadrants: (0..<4).map { quadrant(target, $0) })
    }
}
