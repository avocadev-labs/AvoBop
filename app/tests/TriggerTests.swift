import Foundation

/// TRIGGER's settings (user request 2026-11-24): a quadrant's own roll threshold and hold time, the kit's tempo,
/// files with and without them, and the gestures the app plays through the engine.
enum TriggerTests {
    static func run(_ check: Check, catalog: ParamCatalog) throws {
        rules(check, catalog)
        try files(check, catalog)
        gestures(check, catalog)
    }

    private static func snareKit(_ catalog: ParamCatalog) -> (Preset, Int) {
        let p = BuiltInPresets.rytm(catalog).first { $0.id == "ar4" }!
        return (p, p.quadrants.firstIndex(where: \.roll) ?? 3)
    }

    /// Grid times of the repeats PressureRoll hands out: strike at 10 ms, `pressure` from 20 ms, release at `end`.
    private static func repeats(_ preset: Preset, _ q: Int, pressure: Double, end: Double = 1.0) -> [Double] {
        var roll = PressureRoll(origin: 0)
        roll.configure(from: preset)
        roll.strike(q, at: 0.010)
        roll.pressure(q, pressure, at: 0.020)
        var out: [Double] = [], t = 0.0
        while t < end {
            t += 0.001
            out += roll.wake(at: t).map(\.at)
        }
        return out
    }

    private static func rules(_ check: Check, _ catalog: ParamCatalog) {
        var (p, sd) = snareKit(catalog)
        check.eq(p.quadrants[sd].rollThreshold, AppConstants.Roll.startPressure, "AR 4's snare keeps the D16 threshold")
        check.eq(p.tempo, AppConstants.Roll.bpm, "kits keep the D16 tempo")
        check.ok(repeats(p, sd, pressure: 0.5).count >= 6, "pressure 50% rolls at the default threshold")

        p.quadrants[sd].rollThreshold = 0.6
        check.eq(repeats(p, sd, pressure: 0.5).count, 0, "a threshold of 60% ignores a 50% press")
        check.ok(repeats(p, sd, pressure: 0.9).count >= 6, "and rolls on a 90% press")

        p.quadrants[sd].rollHoldMs = 400
        let late = repeats(p, sd, pressure: 0.9)
        check.ok((late.first ?? 0) >= 0.410, "the hold time delays the first repeat (\(late.first ?? 0) s)")

        p.tempo = 120
        let slow = repeats(p, sd, pressure: 0.9)
        let gaps = zip(slow, slow.dropFirst()).map { $1 - $0 }
        check.ok(!gaps.isEmpty && gaps.allSatisfy { abs($0 - 0.125) < 1e-6 }, "1/16 at 120 BPM = 125 ms apart")
    }

    private static func files(_ check: Check, _ catalog: ParamCatalog) throws {
        let (current, sd) = snareKit(catalog)
        let json = current.json
        check.ok(json["quadrants"]?[sd]?["rollThreshold"] == nil && json["quadrants"]?[sd]?["rollHoldMs"] == nil,
                 "default threshold and hold time are not written (files stay as before)")

        // a file from before TRIGGER: no tempo
        var old = dropping(json, "tempo")
        old.set("name", .string("Old kit"))
        let res = PresetValidator.validate(try JSON.parse(Data(old.serialized().utf8)), catalog: catalog)
        check.eq(res.errors, [], "an older file reads without errors")
        check.eq(res.preset.tempo, AppConstants.Roll.bpm, "an older file reads the D16 tempo")
        check.eq(res.preset.quadrants, current.quadrants, "older quadrants, rolls and mappings load unchanged")

        var edited = current
        edited.tempo = 96
        edited.quadrants[sd].rollThreshold = 0.55
        edited.quadrants[sd].rollHoldMs = 220
        let back = PresetValidator.validate(try JSON.parse(Data(edited.json.serialized().utf8)), catalog: catalog)
        check.eq(back.errors, [], "a kit with its own tempo, threshold and hold time is valid")
        check.eq(back.preset, edited, "tempo, threshold and hold time survive a JSON round trip")

        var wild = edited.json
        wild.set("tempo", .number(900))
        let bad = PresetValidator.validate(wild, catalog: catalog)
        check.eq(bad.preset.tempo, AppConstants.Roll.bpm, "an out-of-range tempo falls back to the default")
        check.eq(bad.errors.count, 1, "and is reported")
    }

    private static func gestures(_ check: Check, _ catalog: ParamCatalog) {
        let (p, sd) = snareKit(catalog)
        let ch = UInt8(p.quadrants[sd].channel - 1), note = UInt8(GestureScript.anyNote)
        let tap = GestureScript.messages(.tap(velocity: 110), preset: p, quadrant: sd)
        check.eq(tap.first?.bytes ?? [], [0x90 | ch, note, 110], "a TAP starts with the strike on the quadrant's channel")
        check.eq(tap.last?.bytes ?? [], [0x80 | ch, note, 0], "and ends with its release")
        check.ok((tap.last?.delay ?? 1) < AppConstants.Roll.armSeconds, "a TAP is released before a roll can arm")
        check.ok(tap.map(\.delay) == tap.map(\.delay).sorted(), "gesture messages are in time order")
        let hold = GestureScript.messages(.hold(velocity: 90, pressure: 0.85), preset: p, quadrant: sd)
        check.ok(hold.contains { $0.bytes == [0xB0 | ch, UInt8(p.global.input.pressure.cc), 108] },
                 "a HOLD ramps pressure on the input profile's CC")
        var input = p.global.input
        input.pressure = InputSpec(type: .chanpressure, cc: 0)
        check.eq(GestureScript.pressure(input, ch, 60, 1), [[0xD0 | ch, 127]], "channel-pressure profiles get channel pressure")

        // the engine sees a gesture exactly as a pad strike: one note-on, one strike
        let engine = MappingEngine(preset: p, catalog: catalog)
        let out = tap.flatMap { engine.route($0.bytes).out }
        check.eq(out.filter { $0.bytes[0] & 0xF0 == 0x90 }.count, 1, "a TAP through the engine is one note-on")
        check.eq(engine.strikeCount[sd], 1, "and one strike")
    }

    /// An object without one key (as an older file would be).
    private static func dropping(_ json: JSON, _ key: String) -> JSON {
        guard case .object(let pairs) = json else { return json }
        return .object(pairs.filter { $0.key != key })
    }
}
