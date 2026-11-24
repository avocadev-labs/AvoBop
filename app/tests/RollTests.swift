import Foundation

/// The pressure roll (one hit per strike, repeats only after a held press past the threshold, release ends it),
/// the simulated gestures, and older preset files without roll/tempo.
enum RollTests {
    static func run(_ check: Check, catalog: ParamCatalog) throws {
        engine(check, catalog)
        gestures(check, catalog)
        try files(check, catalog)
    }

    /// AR 1 with the snare's roll at its defaults; returns the preset and the snare's quadrant.
    private static func kit(_ catalog: ParamCatalog) -> (Preset, Int) {
        let p = BuiltInPresets.rytm(catalog)[0]
        let sd = p.quadrants.firstIndex { MappingConstants.rytmTracks[$0.instrument] == "SD" } ?? 0
        return (p, sd)
    }

    /// Runs the engine for `ms` in 2 ms ticks and returns (ms since start, message) for every note-on.
    private static func noteOns(_ e: MappingEngine, _ ms: Double, from start: Double = 0) -> [(Double, OutMessage)] {
        var t = start, out: [(Double, OutMessage)] = []
        while t < start + ms {
            t += 2
            out += e.tick(2).filter { $0.bytes[0] & 0xF0 == 0x90 }.map { (t, $0) }
        }
        return out
    }

    private static func engine(_ check: Check, _ catalog: ParamCatalog) {
        let (p, sd) = kit(catalog)
        check.ok(p.quadrants[sd].roll.enabled, "AR 1's snare rolls under pressure")
        check.eq(p.quadrants.filter(\.roll.enabled).count, 1, "only the snare rolls in AR 1")
        let ch = UInt8(p.quadrants[sd].channel - 1), cc = UInt8(p.global.input.pressure.cc)

        // a hard tap: pressure spikes past the threshold but the pad is let go before the hold time
        var e = MappingEngine(preset: p, catalog: catalog)
        let strike = e.route([0x90 | ch, 60, 120]).out.filter { $0.bytes[0] & 0xF0 == 0x90 }
        _ = e.route([0xB0 | ch, cc, 127])
        let during = noteOns(e, 60)
        _ = e.route([0x80 | ch, 60, 0])
        check.eq(strike.count + during.count, 1, "a hard tap is one note-on")
        check.eq(e.strikeCount[sd], 1, "a hard tap is one strike")
        check.ok(e.tick(2).isEmpty && !e.needsTick, "nothing ticks after the release")

        // a held press past the threshold rolls after the hold time, at 1/32 of 120 BPM
        e = MappingEngine(preset: p, catalog: catalog)
        _ = e.route([0x90 | ch, 60, 90])
        _ = e.route([0xB0 | ch, cc, 100])
        let rolled = noteOns(e, 500)
        check.ok(rolled.allSatisfy(\.1.isRoll), "repeats are marked as roll, not strikes")
        check.ok((rolled.first?.0 ?? 0) >= 150, "the first repeat waits for the hold time")
        check.eq(rolled.count, 6, "350 ms of rolling at 62.5 ms = 6 repeats")
        check.ok(rolled.allSatisfy { $0.1.bytes[2] == 100 }, "repeat velocity follows pressure")
        check.ok(e.rolling[sd], "the roll reports itself")

        // pressure falling below threshold − hysteresis stops it; pressing again restarts it; the release ends it
        _ = e.route([0xB0 | ch, cc, UInt8((p.quadrants[sd].roll.threshold - RollLimits.hysteresis - 0.02) * 127)])
        check.eq(noteOns(e, 200).count, 0, "easing off the pressure stops the roll")
        _ = e.route([0xB0 | ch, cc, 110])
        check.ok(noteOns(e, 100).count >= 1, "pressing again rolls again while still held")
        let release = e.route([0x80 | ch, 60, 0]).out
        check.ok(release.contains { $0.bytes[0] & 0xF0 == 0x80 } && !e.rolling[sd], "the release sends the note-off and ends the roll")
        check.eq(noteOns(e, 200).count, 0, "nothing repeats after the release")
        check.eq(e.strikeCount[sd], 1, "the whole hold is one strike")

        // a quadrant without a roll never repeats
        let bd = p.quadrants.firstIndex { MappingConstants.rytmTracks[$0.instrument] == "BD" } ?? 0
        let bch = UInt8(p.quadrants[bd].channel - 1)
        e = MappingEngine(preset: p, catalog: catalog)
        _ = e.route([0x90 | bch, 60, 90])
        _ = e.route([0xB0 | bch, cc, 127])
        check.eq(noteOns(e, 500).count, 0, "a quadrant with no roll stays one hit however hard it is held")
    }

    private static func gestures(_ check: Check, _ catalog: ParamCatalog) {
        let (p, sd) = kit(catalog)
        let ch = UInt8(p.quadrants[sd].channel - 1)
        let tap = GestureScript.messages(.tap(velocity: 110), preset: p, quadrant: sd)
        check.eq(tap.first?.bytes ?? [], [0x90 | ch, UInt8(GestureScript.anyNote), 110], "a TAP starts with the strike on the quadrant's channel")
        check.eq(tap.last?.bytes ?? [], [0x80 | ch, UInt8(GestureScript.anyNote), 0], "and ends with its release")
        check.ok(tap.map(\.delay) == tap.map(\.delay).sorted(), "gesture messages are in time order")
        let hold = GestureScript.messages(.hold(velocity: 90, pressure: 0.85), preset: p, quadrant: sd)
        check.ok(hold.contains { $0.bytes == [0xB0 | ch, 20, 108] }, "a HOLD ramps pressure on the input profile's CC")
        var at = p.global.input
        at.pressure = InputSpec(type: .chanpressure, cc: 0)
        check.eq(GestureScript.pressure(at, ch, 60, 1), [[0xD0 | ch, 127]], "channel-pressure profiles get channel pressure")
    }

    private static func files(_ check: Check, _ catalog: ParamCatalog) throws {
        // a file from before the roll (AR 1 has a rolling snare): no tempo, no roll fields
        let current = BuiltInPresets.rytm(catalog)[0]
        var old = dropping(current.json, "tempo")
        old.set("quadrants", .array((old["quadrants"]?.array ?? []).map { dropping($0, "roll") }))
        let res = PresetValidator.validate(try JSON.parse(Data(old.serialized().utf8)), catalog: catalog)
        check.eq(res.errors, [], "an older file reads without errors")
        check.eq(res.preset.tempo, RollLimits.defaultTempo, "an older file reads tempo 120")
        check.ok(res.preset.quadrants.allSatisfy { !$0.roll.enabled }, "older quadrants have no roll")
        check.eq(res.preset.quadrants.map(\.mods), current.quadrants.map(\.mods), "older mappings load unchanged")
        check.eq(res.preset.quadrants.map(\.instrument), current.quadrants.map(\.instrument), "older kits keep their sounds")

        var p = BuiltInPresets.rytm(catalog)[0]
        p.tempo = 96
        p.quadrants[0].roll = RollSettings(enabled: true, threshold: 0.6, holdMs: 220, division: .sixteenthTriplet, followPressure: false)
        let back = PresetValidator.validate(try JSON.parse(Data(p.json.serialized().utf8)), catalog: catalog)
        check.eq(back.errors, [], "a kit with rolls and tempo is valid")
        check.eq(back.preset, p, "rolls and tempo survive a JSON round trip")
    }

    /// An object without one key (as an older file would be).
    private static func dropping(_ json: JSON, _ key: String) -> JSON {
        guard case .object(let pairs) = json else { return json }
        return .object(pairs.filter { $0.key != key })
    }
}
