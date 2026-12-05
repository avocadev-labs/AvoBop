/// The Native Expression Profile (D18): what it writes and what it leaves alone.
enum NativeProfileTests {
    static func run(_ check: Check) {
        var original = PadTests.realPad(slot: 0)
        original[PadFields.quad(2, .density)] = 2      // user settings the profile must keep
        original[PadFields.quad(1, .gain)] = 150
        let f = NativeProfile.fields(original)
        check.eq((0..<4).map { f[PadFields.quad($0, .channel)] }, [0, 1, 2, 3], "one channel per quadrant")
        check.eq((0..<4).map { f[PadFields.note($0, 0)] }, [3, 1, 0, 4], "notes kept")
        check.eq(f[PadFields.quad(2, .density)], 2, "strike density kept")
        check.eq(f[PadFields.quad(1, .gain)], 150, "quadrant gain kept")
        check.eq(PadFields.name(f), NativeProfile.name, "named")
        for q in 0..<4 {
            check.eq(PadFields.modSource(f, q, 0).source, .velocity, "q\(q) modline 1 velocity")
            check.eq(f[PadFields.mod(q, 0, .curve)], 0, "q\(q) velocity linear")
            let cc = (1...4).map { PadFields.modType(f, q, $0).cc }
            check.eq(cc, [20, 21, 22, 23], "q\(q) CC 20-23")
            let sources = (1...4).map { PadFields.modSource(f, q, $0).source }
            check.eq(sources, [.pressure, .radius, .initialRadius, .relativeRadius], "q\(q) sources")
            check.eq(PadFields.modType(f, q, 5).type, "pitchbend", "q\(q) modline 6 pitch bend")
            check.eq(PadFields.modSource(f, q, 5).source, .pressure, "q\(q) pitch bend = pressure")
            check.eq((1...5).map { f[PadFields.mod(q, $0, .min)] }, [0, 0, 0, 0, 0], "q\(q) full range")
        }
        let radius = NativeProfile.fields(original, pitchBend: .radius)
        check.eq(PadFields.modSource(radius, 3, 5).source, .radius, "pitch bend source selectable")
        check.ok(NativeProfile.isApplied(f) && NativeProfile.isApplied(radius), "recognised when applied")
        check.ok(!NativeProfile.isApplied(original), "not recognised on the user's preset")
        let input = PadFields.toInput(f)
        check.eq(input.channels, [1, 2, 3, 4], "app reads channels 1-4")
        check.eq(input.input[.pressure], InputSpec(type: .cc, cc: 20), "app reads pressure on CC 20 (first modline)")
    }
}
