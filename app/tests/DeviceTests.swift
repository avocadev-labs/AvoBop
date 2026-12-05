import Foundation

/// The built-in device presets (C → D → A → B), D-Thing actions on the wire and the D14 preset fields.
enum DeviceTests {
    private static let order = ["C", "D", "A", "B"]

    static func run(_ check: Check, catalog: ParamCatalog) throws {
        builtIns(check, catalog)
        rytmWire(check, catalog)
        dthingWire(check, catalog)
        roundTrip(check, catalog)
        check.eq(UMP.channelWords([0xFA, 0xB0, 17, 80, 0xFC]), [0x10FA_0000, 0x20B0_1150, 0x10FC_0000],
                 "real-time bytes become UMP system words between channel messages")
    }

    /// The tracks/functions of a preset read in performance order.
    private static func names(_ p: Preset, _ catalog: ParamCatalog) -> [String] {
        let target = TargetInfo.of(p.target, catalog)
        return MappingConstants.performanceOrder.map { q in
            let quad = p.quadrants[q]
            return quad.label.isEmpty ? target.instruments[quad.instrument] : quad.label
        }
    }

    private static func builtIns(_ check: Check, _ catalog: ParamCatalog) {
        check.eq(MappingConstants.performanceOrder.map { MappingConstants.quadrantLetters[$0] }, order, "performance order is C D A B")
        let all = BuiltInPresets.all(catalog)
        check.eq(all.map(\.id), BuiltInPresets.rytmIds + BuiltInPresets.dthingIds, "seven built-ins with stable ids")
        let expected = [["BD", "SD", "RS", "CP"], ["BT", "LT", "MT", "HT"], ["CH", "OH", "CY", "CB"], ["BD", "Snare Roll", "RS", "CP"],
                        ["Trigger", "Accent", "Reset", "Fill"], ["Step", "Run", "Stop", "Reset"],
                        ["Pitch", "Filter", "Decay", "Modulation Amount"]]
        for (p, names) in zip(all, expected) { check.eq(self.names(p, catalog), names, "\(p.name): C D A B = \(names)") }
        for p in all {
            let res = PresetValidator.validate(p.json, catalog: catalog)
            check.eq(res.errors, [], "\(p.id) is a valid preset")
            check.eq(res.preset, p, "\(p.id) survives a JSON round trip")
        }
        let target = TargetInfo.of(.dthing, catalog)
        guard let dt3 = all.first(where: { $0.id == "dt3" }) else { check.ok(false, "D-THING 3 exists"); return }
        check.ok(dt3.quadrants.allSatisfy { target.action($0.action)?.isAvailable == false }, "D-THING 3 functions are all unavailable")
        check.ok(target.actions.filter { !$0.isAvailable }.allSatisfy { $0.reason != nil && $0.suggest != nil },
                 "every unavailable D-Thing function carries a reason and a suggestion")
    }

    /// AR 1: C hits BD, D hits SD, A hits RS, B hits CP, each as note 60 on the track's own channel; pressure goes
    /// to the track the quadrant plays.
    private static func rytmWire(_ check: Check, _ catalog: ParamCatalog) {
        var ar1 = BuiltInPresets.rytm(catalog)[0]
        for q in 0..<4 { ar1.quadrants[q].channel = q + 1 }   // the pad's template: A–D on channels 1–4
        let engine = MappingEngine(preset: ar1, catalog: catalog)
        for (letter, trackChannel) in zip(order, [1, 2, 3, 4]) {
            let q = MappingConstants.quadrantLetters.firstIndex(of: letter)!
            let hit = engine.route([UInt8(0x90 + q), 60, 100]).out.last
            check.eq(hit.map { hex($0.bytes) }, hex([UInt8(0x90 + trackChannel - 1), 60, 100]), "AR 1 \(letter) → note 60 ch\(trackChannel)")
            _ = engine.route([UInt8(0x80 + q), 60, 0])
        }
        let c = MappingConstants.quadrantLetters.firstIndex(of: "C")!
        let pressure = engine.route([UInt8(0xB0 + c), 20, 127]).out
        check.eq(pressure.map { hex($0.bytes) }, [hex([0xB0, 74, 127])], "AR 1 C pressure → BD filter cutoff (CC74 on BD's channel 1)")
        let b = MappingConstants.quadrantLetters.firstIndex(of: "B")!
        let reverb = engine.route([UInt8(0xB0 + b), 20, 127]).out
        check.eq(reverb.map { hex($0.bytes) }, [hex([0xB3, 83, 127])], "AR 1 B pressure → CP reverb send (CC83 on CP's channel 4)")
    }

    private static func dthingWire(_ check: Check, _ catalog: ParamCatalog) {
        func hits(_ preset: Preset, _ letter: String, times: Int = 1) -> [String] {
            var p = preset
            for q in 0..<4 { p.quadrants[q].channel = q + 1 }
            let engine = MappingEngine(preset: p, catalog: catalog)
            let q = MappingConstants.quadrantLetters.firstIndex(of: letter)!
            var out: [String] = []
            for _ in 0..<times {
                out += engine.route([UInt8(0x90 + q), 60, 100]).out.map { hex($0.bytes) }
                out += engine.route([UInt8(0x80 + q), 60, 0]).out.map { hex($0.bytes) }
            }
            return out
        }
        let dt = BuiltInPresets.dthing(catalog)
        check.eq(hits(dt[0], "C"), ["90 3C 64", "80 3C 00"], "DRUM C Trigger plays step 1 (note 60)")
        check.eq(hits(dt[0], "D"), ["90 47 64", "80 47 00"], "DRUM D Accent plays step 8 (note 71)")
        check.eq(hits(dt[0], "A"), ["FA"], "DRUM A Reset sends MIDI Start")
        check.eq(hits(dt[0], "B"), ["B0 11 50", "B0 11 00"], "DRUM B Fill: pattern Random while held, Normal on release")
        check.eq(hits(dt[1], "C", times: 3), ["90 3C 64", "80 3C 00", "90 3E 64", "80 3E 00", "90 40 64", "80 40 00"],
                 "SEQUENCER C Step walks steps 1, 2, 3")
        check.eq(hits(dt[1], "D") + hits(dt[1], "A"), ["FA", "FC"], "SEQUENCER D Run = Start, A Stop = Stop")
        check.eq(hits(dt[2], "C") + hits(dt[2], "D"), [], "MODULATION: unavailable functions send nothing")
    }

    private static func roundTrip(_ check: Check, _ catalog: ParamCatalog) {
        var p = BuiltInPresets.dthing(catalog)[0]
        p.destination = "Companion In (D-Thing)"
        p.hardwareSlot = 2
        let back = PresetValidator.validate(p.json, catalog: catalog)
        check.eq(back.preset.destination, p.destination, "destination round-trips")
        check.eq(back.preset.hardwareSlot, 2, "hardware slot round-trips")
        check.eq(p.json["profile"]?["device"]?.string, "Serendipity D-Thing (Moog DFAM)", "profile names the device")
        let old = PresetDefaults.preset(TargetInfo.of(.rytm, catalog)).json
        guard case .object(let pairs) = old else { return check.ok(false, "a preset is a JSON object") }
        let legacy = JSON.object(pairs.filter { !["id", "destination", "hardwareSlot", "profile"].contains($0.key) })
        let res = PresetValidator.validate(legacy, catalog: catalog)
        check.eq(res.errors, [], "a file without the D14 fields loads cleanly")
        check.eq(res.preset.hardwareSlot, 0, "and leaves the pad alone")
        var wrong = BuiltInPresets.rytm(catalog)[0].json
        wrong = wrong.merged(with: try! JSON.parse(Data(#"{"quadrants": {"0": {"action": "run"}}}"#.utf8)))
        check.eq(PresetValidator.validate(wrong, catalog: catalog).errors.count, 1, "a D-Thing action on a Rytm quadrant is reported")
    }
}
