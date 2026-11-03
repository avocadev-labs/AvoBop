import Foundation

/// BopPad SysEx and field checks against bytes the BopPad Editor itself produces (tests/test_boppad.js).
enum PadTests {
    static func run(_ check: Check, repo: URL) throws {
        // the editor's template, field by field (index, name, value with preset_num 1); name chars "" = 0
        let tsv = try String(contentsOf: repo.appendingPathComponent("shared/fixtures/boppad_template.tsv"), encoding: .utf8)
        let expected = tsv.split(separator: "\n").map { line -> Int in
            let v = line.split(separator: "\t", omittingEmptySubsequences: false)[2]
            return v == "\"\"" ? 0 : Int(v) ?? -999
        }
        check.eq(PadFields.template(slot: 1), expected, "template matches the editor's template")

        let msg = PadSysex.presetMessage(PadFields.template(slot: 1), slot: 1)
        check.eq(msg.count, 531, "preset message is 531 bytes")
        check.eq(hex(Array(msg.prefix(26))), "F0 00 01 5F 7A 75 00 01 22 20 21 01 40 01 03 00 00 05 10 7F 7F 32 7F 01 7F 56",
                 "preset message head")
        check.eq(hex(Array(msg.suffix(2))), "08 F7", "preset message tail")
        let payload = PadSysex.unpack(Array(msg[10..<(msg.count - 1)]))
        check.eq(payload[3 + 448], 0xFA, "checksum of the template in slot 1")

        check.eq(PadFields.note(1, 0), 146, "B note 1 is field 146")
        check.eq(hex(PadSysex.editMessage(index: 146, value: 36)), "F0 00 01 5F 7A 75 00 01 22 21 21 01 00 12 24 00 00 09 F7",
                 "live edit bytes")
        check.eq(hex(PadSysex.requestPresets()), "F0 00 01 5F 7A 75 00 01 33 05 F7", "preset request bytes")

        let bytes: [UInt8] = [0xA1, 0x7F, 0x80, 0xFF, 1, 2, 3, 4, 200]
        check.eq(Array(PadSysex.unpack(PadSysex.pack(bytes)).prefix(bytes.count)), bytes, "pack/unpack round trip")

        // a 522-byte dump as the pad sends it, with uint8 gain > 127 and negative int8 fields
        var f = PadFields.template(slot: 3)
        f[PadFields.quad(0, .gain)] = 175
        f[PadFields.mod(2, 1, .type)] = PadFields.TypeCode.chanpressure
        f[PadFields.note(0, 0)] = 3
        f[PadFields.quad(3, .channel)] = 13
        let dump = PadSysex.dump(f)
        check.eq(dump.count, 522, "dump length")
        let parsed = PadSysex.parseDump(dump)
        check.eq(parsed?.slot, 3, "dump slot")
        check.eq(parsed?.fields ?? [], f, "dump parses back to the same 448 fields")
        check.eq(PadSysex.dump(parsed?.fields ?? []), dump, "fields re-pack to the same 522 bytes")
        check.ok(PadSysex.parseDump(Array(dump.dropFirst())) == nil, "wrong length is not a dump")

        // AVO BOP input profile -> pad -> back
        var input = InputProfile()
        input.radius = InputSpec(type: .polypressure, cc: 0)
        input.relativeRadius = InputSpec(type: .none, cc: 0)
        let matched = PadFields.fromInput(PadFields.template(), channels: [1, 2, 3, 9], notes: [-1, -1, -1, -1], input: input)
        let back = PadFields.toInput(matched)
        check.eq(back.input[.pressure], InputSpec(type: .cc, cc: 20), "pressure survives the pad")
        check.eq(back.input[.radius], InputSpec(type: .polypressure, cc: 0), "radius survives the pad")
        check.eq(back.input[.initialRadius], InputSpec(type: .cc, cc: 22), "initial radius survives the pad")
        check.eq(back.input[.relativeRadius], InputSpec(type: .none, cc: 0), "relative radius off survives the pad")
        check.eq(back.channels, [1, 2, 3, 9], "quadrant channels survive the pad")
        check.eq(PadFields.modSource(matched, 2, 0).source, .velocity, "modline 1 plays with velocity")
        check.eq(matched[PadFields.note(1, 0)], 49, "a quadrant without a note gets C3+q")
        var shared = matched
        shared[PadFields.quad(1, .channel)] = 0
        check.eq(PadFields.toInput(shared).notes, [48, 49, -1, -1], "quadrants sharing a channel get a note filter")
        check.eq(PadFields.diff(matched, shared).map { [$0.index, $0.value] }, [[PadFields.quad(1, .channel), 0]],
                 "diff lists the changed field")
        check.eq(PadFields.name(PadFields.template()), "", "template has no name")
    }

    /// The pad as it was on 2026-11-04: A–D notes 3/1/0/4, all on channel 14, modline 1 = velocity, nothing else.
    static func realPad(slot: Int) -> [Int] {
        var f = PadFields.template(slot: slot)
        for (q, n) in [3, 1, 0, 4].enumerated() {
            f[PadFields.note(q, 0)] = n
            f[PadFields.quad(q, .channel)] = 13
            f[PadFields.mod(q, 0, .source)] = 0
        }
        return f
    }

    static func runMatch(_ check: Check, catalog: ParamCatalog) {
        var state = PadState()
        state.requested()
        check.eq((0...4).map { state.receive(PadSysex.dump(realPad(slot: $0))) }, [0, 1, 2, 3, 4], "five dumps: edit buffer, slots 1-4")
        check.eq(state.isReading, false, "reading done after five dumps")
        guard let edit = state.editBuffer else { check.ok(false, "edit buffer read"); return }
        check.eq(PadState.summary(edit)[0], "A  note 3  ch14  modline1 velocity", "probe line for A")
        var identity: [UInt8] = [0xF0, 0x7E, 0x00, 0x06, 0x02] + Array(repeating: 0, count: 13) + [0xF7]
        identity[15] = 3; identity[16] = 0; identity[17] = 3
        state.receive(identity)
        check.eq(state.firmware, "3.0.3", "firmware from the identity reply")

        let defaults = PresetDefaults.preset(TargetInfo.of(.rytm, catalog))
        let followed = PadMatch.follow(edit, defaults)
        check.eq(followed.quadrants.map(\.channel), [14, 14, 14, 14], "follow: every quadrant listens on ch14")
        check.eq(followed.quadrants.map(\.note), [3, 1, 0, 4], "follow: note filters tell the quadrants apart")
        check.eq(PadMatch.missingSources(followed), [.pressure, .radius], "pressure/radius rows have no pad input yet")
        let written = PadMatch.fieldsToWrite(edit, followed)
        check.eq(PadFields.modType(written, 0, 1).cc, 20, "write: modline 2 sends pressure on CC20")
        check.eq(written[PadFields.note(2, 0)], 0, "write keeps C on note 0")
        let back = PadMatch.follow(written, followed)
        check.eq(PadMatch.missingSources(back), [], "after the write every used source is read")
        check.eq(back.quadrants.map(\.note), [3, 1, 0, 4], "after the write the notes are unchanged")
    }
}
