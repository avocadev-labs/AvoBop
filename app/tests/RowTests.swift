/// The mapping list: rows read from a preset show the exact message, and row edits land in the right preset fields.
enum RowTests {
    static func run(_ check: Check, catalog: ParamCatalog) throws {
        let list = MappingList(catalog: catalog)
        var preset = PresetDefaults.preset(TargetInfo.of(.rytm, catalog))
        preset.quadrants[0].instrument = 3   // A plays CP
        let rows = list.rows(preset)
        check.eq(rows.count, 4 + 12, "4 trigger rows + 3 default slots per quadrant")
        let a = rows.filter { $0.quadrant == 0 }
        check.eq(a.map(\.element), [.velocity, .pressure, .radius, .velocity], "A: hit, pressure, radius, velocity")
        check.eq([a[0].track, a[0].section, a[0].message, RowLabels.channel(a[0].channel)], ["CP", "TRIG", "note 3", "ch14"],
                 "A hit row: CP trig note 3 ch14")
        check.eq([a[1].track, a[1].section, a[1].parameter, a[1].message, RowLabels.channel(a[1].channel)],
                 ["CP", "FLTR", "Cutoff", "CC74", "ch4"], "A pressure row: CP FLTR Cutoff CC74 ch4")
        check.eq([a[3].section, a[3].parameter, a[3].message], ["AMP", "Decay", "CC80"], "A velocity row: AMP Decay CC80")

        // a slot aimed at another track uses the channel override
        let pressureA = RowID(quadrant: 0, slot: 0)
        preset = list.setTrack(preset, pressureA, 0)
        check.eq(preset.quadrants[0].mods[0].channel, 1, "BD's channel becomes the override")
        check.eq(list.rows(preset)[1].track, "BD", "row shows BD")
        preset = list.setTrack(preset, pressureA, 3)
        check.eq(preset.quadrants[0].mods[0].channel, 0, "the quadrant's own track clears the override")

        // parameters: 14-bit and FX
        preset = list.setParameter(preset, pressureA, "lfo.depth")
        check.eq([list.rows(preset)[1].message, "\(preset.quadrants[0].mods[0].max)"], ["CC109+118", "16383"],
                 "LFO depth is CC 109+118, full 14-bit window")
        preset = list.setParameter(preset, pressureA, "fx.delay.time")
        check.eq([list.rows(preset)[1].track, RowLabels.channel(list.rows(preset)[1].channel)], ["FX", "ch13"], "FX goes to ch13")

        // add / move / remove
        guard let (added, id) = list.add(preset, preferred: 0) else { check.ok(false, "add found a slot"); return }
        check.eq(id, RowID(quadrant: 0, slot: 3), "add uses A's free slot")
        check.eq(added.quadrants[0].mods[3].source, .initialRadius, "add picks a gesture A does not use yet")
        let (moved, movedId) = list.move(added, id, to: 1)
        check.eq(movedId, RowID(quadrant: 1, slot: 3), "move goes to B's free slot")
        check.eq(moved.quadrants[0].mods[3].enabled, false, "the old slot is freed")
        check.eq(list.remove(moved, movedId).quadrants[1].mods[3].enabled, false, "remove frees the slot")
        check.eq(list.remove(moved, RowID(quadrant: 1, slot: nil)), moved, "trigger rows cannot be removed")

        // edits clamp the window to the parameter range
        let clamped = list.editSlot(preset, pressureA) { $0.max = 9999 }
        check.eq(clamped.quadrants[0].mods[0].max, 127, "max clamps to the parameter range")

        // quadrants sharing a channel: only the first gets expression
        var shared = preset
        for q in 0..<4 { shared.quadrants[q].channel = 14 }
        check.eq(list.shadowedExpression(shared), [1, 2, 3], "B-D pressure rows are shadowed by A on a shared channel")
    }
}
