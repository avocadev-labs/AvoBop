import Foundation

/// Preset validation at the boundary (tests/test_core.js "validation at the boundary") plus a JSON round trip.
enum ValidationTests {
    static func run(_ check: Check, repo: URL, catalog: ParamCatalog) throws {
        let rytm = TargetInfo.of(.rytm, catalog)
        check.eq(PresetValidator.validate(.object([]), catalog: catalog).ok, false, "rejects a non-preset")
        let newer = JSON.object([("format", .string("avobop.preset")), ("version", .number(99))])
        check.eq(PresetValidator.validate(newer, catalog: catalog).ok, false, "rejects a newer version")

        var bad = PresetDefaults.preset(rytm).json
        bad = bad.merged(with: try JSON.parse(Data("""
            {"global": {"autoChannel": 40}, "instruments": {"4": {"machine": "BD HARD"}},
             "quadrants": {"0": {"mods": {"0": {"dest": "made.up"}}}, "1": {"chromaticNote": 80}, "2": {"instrument": 12}}}
            """.utf8)))
        let res = PresetValidator.validate(bad, catalog: catalog)
        check.eq(res.ok, true, "partially bad preset still loads")
        check.eq(res.errors.count, 5, "five field errors reported: \(res.errors.joined(separator: "; "))")
        check.eq(res.preset.global.autoChannel, 14, "bad channel falls back to default")
        check.eq(res.preset.instruments[4].machine, "", "BD machine refused on the BT track")
        check.eq(res.preset.quadrants[0].mods[0].enabled, false, "unknown destination disables the slot")
        check.eq(res.preset.quadrants[2].instrument, 8, "bad instrument index falls back to the quadrant default")

        // version 1: per-instrument settings move into the quadrants
        let v1Instruments = MappingConstants.rytmTracks.enumerated().map { i, id in
            JSON.object([("id", .string(id)), ("machine", .string("")),
                         ("triggerMode", .string(i == 3 ? "chromatic" : "normal")), ("triggerNote", .number(Double(i))),
                         ("chromaticNote", .number(44)),
                         ("mods", .array([.object([("enabled", .bool(true)), ("source", .string("radius")),
                                                   ("dest", .string("lfo.speed"))])]))])
        }
        let v1 = JSON.object([("format", .string("avobop.preset")), ("version", .number(1)), ("name", .string("Old")),
                              ("selected", .number(3)), ("instruments", .array(v1Instruments))])
        let mig = PresetValidator.validate(v1, catalog: catalog)
        check.eq(mig.ok && mig.preset.target == .rytm && mig.preset.name == "Old", true, "version 1 migrates, playing the Rytm")
        check.eq(mig.preset.quadrants[0].instrument, 3, "quadrant A takes the v1 selected instrument")
        check.eq(mig.preset.quadrants[0].triggerMode, .chromatic, "quadrant A adopts that instrument's trigger mode")
        check.eq(mig.preset.quadrants[1].mods[0].dest, "lfo.speed", "quadrant B adopts SD's v1 slots")

        // the repo's default preset and a write/read round trip
        let shared = try JSON.parse(Data(contentsOf: repo.appendingPathComponent("shared/presets/Default.avobop.json")))
        let def = PresetValidator.validate(shared, catalog: catalog)
        check.eq(def.errors, [], "shared Default.avobop.json is valid")
        check.eq(def.preset, PresetDefaults.preset(rytm), "shared Default.avobop.json equals the defaults")
        var edited = def.preset
        edited.quadrants[2].mods[1] = ModSlot(enabled: true, source: .relativeRadius, dest: "lfo.depth", min: 10, max: 16000,
                                             gain: 1.5, offset: -0.25, curve: .scurve, invert: true, smoothing: 0.3, channel: 9,
                                             release: .original, base: 3, original: 99)
        let text = edited.json.serialized()
        let reread = PresetValidator.validate(try JSON.parse(Data(text.utf8)), catalog: catalog)
        check.eq(reread.errors, [], "written preset validates")
        check.eq(reread.preset, edited, "preset survives write and read")
    }
}
