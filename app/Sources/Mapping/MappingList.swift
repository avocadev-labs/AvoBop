/// The preset seen as a flat list of mapping rows, and the edits the rows make. Rows are a view of the preset (v3):
/// each quadrant has one trigger row and one row per enabled slot, so the file format and the engine stay the contract's.
/// A modulation row may send to another track than its quadrant's own: that is the slot's channel override
/// (`mods[i].channel`) set to that track's channel.
struct MappingList {
    let routing: Routing

    init(catalog: ParamCatalog) { routing = Routing(catalog: catalog) }

    private func target(_ preset: Preset) -> TargetInfo { TargetInfo.of(preset.target, routing.catalog) }

    // MARK: reading

    /// Every row in display order: A trigger, A slots, B trigger, …
    func rows(_ preset: Preset) -> [MappingRow] {
        (0..<4).flatMap { q -> [MappingRow] in
            [triggerRow(preset, q)] + (0..<MappingConstants.slotsPerQuadrant).compactMap { slotRow(preset, q, $0) }
        }
    }

    private func triggerRow(_ preset: Preset, _ q: Int) -> MappingRow {
        let quad = preset.quadrants[q], t = routing.triggerTarget(preset, q), info = target(preset)
        let track = info.instruments[quad.instrument].replacingOccurrences(of: "STEP ", with: "S")   // fits the track column
        func row(_ track: String, _ parameter: String, _ message: String, _ channel: Int) -> MappingRow {
            MappingRow(id: RowID(quadrant: q, slot: nil), element: .velocity, track: track, section: "TRIG",
                       parameter: parameter, message: message, channel: channel, range: 0...127)
        }
        guard preset.target == .dthing, let action = info.action(quad.action) else {
            let name = quad.label.isEmpty ? (quad.triggerMode == .chromatic ? "chromatic" : "trig") : quad.label
            return row(track, name, "note \(t.note)" + (quad.roll ? " + roll" : ""), t.channel)
        }
        let name = quad.label.isEmpty ? action.name : quad.label, notes = info.notes
        switch action.kind {
        case .step?: return row(track, name, "note \(t.note)", t.channel)
        case .next?: return row("NEXT", name, "notes \(notes.first ?? 0)–\(notes.last ?? 0)", t.channel)
        case .start?: return row("UNIT", name, "Start FA", MappingRow.systemChannel)
        case .continue?: return row("UNIT", name, "Cont. FB", MappingRow.systemChannel)
        case .stop?: return row("UNIT", name, "Stop FC", MappingRow.systemChannel)
        case .fill?: return row("UNIT", name, "CC17 RND", t.channel)
        case nil: return row("—", name, "unavailable", 0)
        }
    }

    private func slotRow(_ preset: Preset, _ q: Int, _ s: Int) -> MappingRow? {
        let slot = preset.quadrants[q].mods[s]
        guard slot.enabled, let dest = routing.destination(preset, q, slot) else { return nil }
        let p = dest.param
        let name = dest.label == p.name ? RowLabels.shortName(p.name, category: p.category) : dest.label
        return MappingRow(id: RowID(quadrant: q, slot: s), element: slot.source, track: trackLabel(preset, q, slot),
                          section: RowLabels.section(p.category), parameter: name,
                          message: RowLabels.message(dest.encoding), channel: dest.channel, range: dest.range)
    }

    /// The instrument a slot's messages reach: the quadrant's own, or the track whose channel the override names.
    /// - Returns: an instrument index, or nil for FX/PERF/unit parameters and channels no track uses
    func trackIndex(_ preset: Preset, _ q: Int, _ slot: ModSlot) -> Int? {
        guard let p = routing.catalog.byId[slot.dest], p.scope == .track else { return nil }
        if slot.channel == 0 { return preset.quadrants[q].instrument }
        return preset.global.trackChannels.firstIndex(of: slot.channel)
    }

    private func trackLabel(_ preset: Preset, _ q: Int, _ slot: ModSlot) -> String {
        if let i = trackIndex(preset, q, slot) { return target(preset).instruments[i] }
        switch routing.catalog.byId[slot.dest]?.scope {
        case .fx: return "FX"
        case .perf: return "PERF"
        case .unit: return target(preset).label.uppercased()
        default: return "ch\(slot.channel)"
        }
    }

    /// Quadrants whose pressure/radius rows never fire: an earlier quadrant listens on the same channel and takes
    /// every expression message on it (docs/MAPPING.md "Input").
    func shadowedExpression(_ preset: Preset) -> [Int] {
        (1..<4).filter { q in
            let ch = preset.quadrants[q].channel
            let shadowed = (0..<q).contains { preset.quadrants[$0].channel == ch }
            return shadowed && preset.quadrants[q].mods.contains { $0.enabled && $0.source != .velocity }
        }
    }

    // MARK: edits (each returns the edited preset; invalid requests return it unchanged)

    /// Adds a modulation row to the first quadrant with a free slot (`preferred` first), on a gesture that quadrant
    /// does not use yet, aimed at the filter cutoff (or the target's first parameter).
    /// - Returns: the edited preset and the new row, nil when all 16 slots are in use
    func add(_ preset: Preset, preferred: Int) -> (Preset, RowID)? {
        for q in [preferred] + (0..<4).filter({ $0 != preferred }) {
            guard let s = preset.quadrants[q].mods.firstIndex(where: { !$0.enabled }) else { continue }
            let used = Set(preset.quadrants[q].mods.filter(\.enabled).map(\.source))
            let source = [ModSource.pressure, .radius, .initialRadius, .relativeRadius, .velocity].first { !used.contains($0) } ?? .pressure
            let db = target(preset).db
            let dest = db.params.first { $0.id == "filter.cutoff" } ?? db.params[0]
            var p = preset
            p.quadrants[q].mods[s] = withDest(PresetDefaults.slot(source, dest.id), dest)
            return (p, RowID(quadrant: q, slot: s))
        }
        return nil
    }

    /// Removes a modulation row (its slot goes back to the default, off). Trigger rows stay: every quadrant plays.
    func remove(_ preset: Preset, _ row: RowID) -> Preset {
        guard let s = row.slot else { return preset }
        var p = preset
        p.quadrants[row.quadrant].mods[s] = PresetDefaults.slot()
        return p
    }

    /// Moves a modulation row to another quadrant's first free slot.
    /// - Returns: the edited preset and the row's new id (unchanged when the quadrant has no free slot)
    func move(_ preset: Preset, _ row: RowID, to q: Int) -> (Preset, RowID) {
        guard let s = row.slot, q != row.quadrant,
              let free = preset.quadrants[q].mods.firstIndex(where: { !$0.enabled }) else { return (preset, row) }
        var p = preset
        p.quadrants[q].mods[free] = p.quadrants[row.quadrant].mods[s]
        p.quadrants[row.quadrant].mods[s] = PresetDefaults.slot()
        return (p, RowID(quadrant: q, slot: free))
    }

    /// Sets the track a row reaches. Trigger row: the quadrant's instrument (all its rows follow). Modulation row: the
    /// quadrant's own track clears the override, another track sets the override to that track's channel; a track
    /// whose channel is OFF cannot be chosen.
    func setTrack(_ preset: Preset, _ row: RowID, _ instrument: Int) -> Preset {
        var p = preset
        guard let s = row.slot else {
            p.quadrants[row.quadrant].instrument = instrument
            return p
        }
        if instrument == p.quadrants[row.quadrant].instrument { p.quadrants[row.quadrant].mods[s].channel = 0 }
        else if p.global.trackChannels[instrument] > 0 { p.quadrants[row.quadrant].mods[s].channel = p.global.trackChannels[instrument] }
        return p
    }

    /// Sets a row's parameter; the window opens to the parameter's full range.
    func setParameter(_ preset: Preset, _ row: RowID, _ paramId: String) -> Preset {
        guard let s = row.slot, let param = routing.catalog.byId[paramId], target(preset).has(paramId) else { return preset }
        var p = preset
        var slot = withDest(p.quadrants[row.quadrant].mods[s], param)
        if param.scope != .track { slot.channel = 0 }
        p.quadrants[row.quadrant].mods[s] = slot
        return p
    }

    /// Applies a change to a modulation row's slot (source, min/max, curve, invert), keeping it enabled.
    func editSlot(_ preset: Preset, _ row: RowID, _ change: (inout ModSlot) -> Void) -> Preset {
        guard let s = row.slot else { return preset }
        var p = preset
        change(&p.quadrants[row.quadrant].mods[s])
        let slot = p.quadrants[row.quadrant].mods[s]
        if let range = routing.destination(p, row.quadrant, slot)?.range {
            p.quadrants[row.quadrant].mods[s].min = clamp(slot.min, range.lowerBound, range.upperBound)
            p.quadrants[row.quadrant].mods[s].max = clamp(slot.max, range.lowerBound, range.upperBound)
        }
        p.quadrants[row.quadrant].mods[s].enabled = slot.source != .off && !slot.dest.isEmpty
        return p
    }

    private func withDest(_ slot: ModSlot, _ param: Param) -> ModSlot {
        var s = slot
        s.dest = param.id
        s.min = param.low
        s.max = param.high
        s.base = clamp(s.base, param.low, param.high)
        s.enabled = s.source != .off
        return s
    }
}
