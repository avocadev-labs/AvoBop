/// The device presets that ship with the app (user request 2026-11-05): three Rytm drum groups and three D-Thing
/// layouts, all in the performer's quadrant order C → D → A → B. A saved file with the same `id` overrides one.
enum BuiltInPresets {
    /// One quadrant of a built-in, in performance order.
    private struct Pad {
        let instrument: Int
        var label = ""
        var action = ""
        var mods: [ModSlot] = []
        var roll = false
    }

    /// The trigger note sent on a Rytm track's own channel (C4: the sound at its own pitch).
    static let rytmTrackNote = 60
    static let rytmIds = ["ar1", "ar2", "ar3", "ar4"]
    static let dthingIds = ["dt1", "dt2", "dt3"]

    /// Every built-in, Rytm first.
    static func all(_ catalog: ParamCatalog) -> [Preset] { rytm(catalog) + dthing(catalog) }

    /// AR 1–3: each quadrant plays one Rytm track; pressure and radius shape that track. AR 4 = AR 1 with a pressure
    /// roll on the snare (D, top left): there pressure sets the roll's dynamics instead of the decay.
    static func rytm(_ catalog: ParamCatalog) -> [Preset] {
        let target = TargetInfo.of(.rytm, catalog)
        func pad(_ track: String, _ pressure: String, _ radius: String) -> Pad {
            Pad(instrument: MappingConstants.rytmTracks.firstIndex(of: track) ?? 0,
                mods: [PresetDefaults.slot(.pressure, pressure), PresetDefaults.slot(.radius, radius)])
        }
        return [
            build(target, id: "ar1", name: "AR 1 — Drum Group 1", [
                pad("BD", "filter.cutoff", "filter.resonance"), pad("SD", "amp.decay", "filter.cutoff"),
                pad("RS", "filter.resonance", "filter.cutoff"), pad("CP", "amp.reverbsend", "amp.delaysend"),
            ]),
            build(target, id: "ar2", name: "AR 2 — Drum Group 2",
                  ["BT", "LT", "MT", "HT"].map { pad($0, "filter.cutoff", "amp.decay") }),
            build(target, id: "ar3", name: "AR 3 — Drum Group 3",
                  ["CH", "OH", "CY", "CB"].map { pad($0, "amp.decay", "filter.cutoff") }),
            build(target, id: "ar4", name: "AR 4 — Snare Roll", [
                pad("BD", "filter.cutoff", "filter.resonance"), snareRoll(target),
                pad("RS", "filter.resonance", "filter.cutoff"), pad("CP", "amp.reverbsend", "amp.delaysend"),
            ]),
        ].map(rytmTriggers)
    }

    /// The SD pad of AR 4: a hit plays SD, held pressure rolls it, radius opens the filter.
    private static func snareRoll(_ target: TargetInfo) -> Pad {
        Pad(instrument: target.instruments.firstIndex(of: "SD") ?? 1, label: "Snare Roll",
            mods: [PresetDefaults.slot(.radius, "filter.cutoff")], roll: true)
    }

    /// D-THING 1–3: the proposed layouts. Functions the DFAM has no MIDI path to keep their action id, so the UI
    /// shows them as unavailable instead of silently doing something else.
    static func dthing(_ catalog: ParamCatalog) -> [Preset] {
        let target = TargetInfo.of(.dthing, catalog)
        func pad(_ action: String, step: Int = 0) -> Pad {
            Pad(instrument: step, label: target.action(action)?.name ?? "", action: action)
        }
        return [
            build(target, id: "dt1", name: "D-THING 1 — DRUM",
                  [pad("trigger"), pad("accent", step: 7), pad("reset"), pad("fill")]),
            build(target, id: "dt2", name: "D-THING 2 — SEQUENCER",
                  [pad("step"), pad("run"), pad("stop"), pad("reset")]),
            build(target, id: "dt3", name: "D-THING 3 — MODULATION",
                  [pad("pitch"), pad("filter"), pad("decay"), pad("modamount")]),
        ]
    }

    /// A preset from four pads given in performance order (C, D, A, B).
    private static func build(_ target: TargetInfo, id: String, name: String, _ pads: [Pad]) -> Preset {
        var p = PresetDefaults.preset(target)
        p.id = id
        p.name = name
        for (pad, q) in zip(pads, MappingConstants.performanceOrder) {
            p.quadrants[q].instrument = pad.instrument
            p.quadrants[q].label = pad.label
            p.quadrants[q].action = pad.action
            p.quadrants[q].roll = pad.roll
            p.quadrants[q].mods = (0..<MappingConstants.slotsPerQuadrant).map { $0 < pad.mods.count ? pad.mods[$0] : PresetDefaults.slot() }
        }
        p.selected = MappingConstants.performanceOrder[0]
        return p
    }

    /// Note 60 on each track's own channel: the route the user heard work on 2026-11-05 (the pad sent it directly).
    private static func rytmTriggers(_ preset: Preset) -> Preset {
        var p = preset
        p.global.normalTriggerChannel = .track
        for q in 0..<4 { p.quadrants[q].triggerNote = rytmTrackNote }
        return p
    }
}
