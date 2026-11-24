import SwiftUI

/// The editor of one mapping row (a popover on the row). Trigger rows: track, trigger mode and what the quadrant
/// listens to. Modulation rows: quadrant, BopPad element, track, parameter, min/max, curve, invert.
struct RowEditor: View {
    @ObservedObject var model: AppModel
    let id: RowID

    private var target: TargetInfo { TargetInfo.of(model.preset.target, model.catalog) }
    private var quadrant: Quadrant { model.preset.quadrants[id.quadrant] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(MappingConstants.quadrantLetters[id.quadrant]).font(Theme.font(20, .black))
                    .foregroundStyle(Theme.quadrant(id.quadrant))
                Text(id.slot == nil ? "Trigger" : "Modulation").font(Theme.font(15, .bold))
                Spacer()
                Button("Done") { model.closeEditor() }.keyboardShortcut(.defaultAction)
            }
            if let s = id.slot { slotFields(s) } else { triggerFields }
        }
        .padding(16)
        .frame(width: 380)
    }

    // MARK: trigger

    @ViewBuilder private var triggerFields: some View {
        TextField(model.preset.target == .dthing ? "Function name" : "Name (default: the track)", text: labelBinding)
        if model.preset.target == .dthing { actionFields }
        if target.action(quadrant.action)?.kind != .next { trackPicker }
        if model.preset.target == .rytm { rytmTriggerFields }
        if target.chromatic {
            Picker("Trigger", selection: binding(\.triggerMode)) {
                Text("Track note").tag(TriggerMode.normal)
                Text("Chromatic").tag(TriggerMode.chromatic)
            }.pickerStyle(.segmented)
            if quadrant.triggerMode == .chromatic {
                Stepper("Chromatic note \(quadrant.chromaticNote) (plays the Rytm's active track)", value: binding(\.chromaticNote),
                        in: MappingConstants.chromaticLow...MappingConstants.chromaticHigh)
            }
        }
        Divider()
        Text("BopPad input").font(Theme.font(12, .bold)).foregroundStyle(.secondary)
        Stepper("Listens on channel \(quadrant.channel)", value: binding(\.channel), in: 1...16)
        Stepper("Note filter: \(quadrant.note < 0 ? "any note" : "note \(quadrant.note)")", value: binding(\.note), in: -1...127)
        Text("WRITE TO PAD makes the pad send this channel and note.").font(.caption).foregroundStyle(.secondary)
    }

    private var labelBinding: Binding<String> {
        Binding(get: { quadrant.label }, set: { model.preset.quadrants[id.quadrant].label = String($0.prefix(MappingConstants.labelLength)) })
    }

    /// D-Thing: what the hit does. Unavailable functions stay selectable (the preset keeps the intent) and say why.
    @ViewBuilder private var actionFields: some View {
        Picker("Action", selection: binding(\.action)) {
            ForEach(target.actions, id: \.id) { a in
                Text(a.isAvailable ? a.name : "\(a.name) (unavailable)").tag(a.id == "trigger" ? "" : a.id)
            }
        }
        if let a = target.action(quadrant.action) {
            if let needs = a.needs { Text("Needs " + needs + ".").font(.caption).foregroundStyle(.secondary) }
            if let reason = a.reason {
                Text(reason).font(.caption).foregroundStyle(Theme.warning)
                if let suggest = a.suggest { Text("Suggested: " + suggest).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    /// Rytm: the note the hit sends and the channel of the track it plays.
    @ViewBuilder private var rytmTriggerFields: some View {
        let trigger = model.list.routing.triggerTarget(model.preset, id.quadrant)
        if quadrant.triggerMode == .normal {
            Stepper(quadrant.triggerNote < 0 ? "Note: the track's own (0–11)" : "Note \(quadrant.triggerNote)",
                    value: binding(\.triggerNote), in: MappingConstants.autoNote...127)
            Picker("Note goes to", selection: $model.preset.global.normalTriggerChannel) {
                Text("Track channel").tag(ChannelRoute.track)
                Text("AUTO channel").tag(ChannelRoute.auto)
            }.pickerStyle(.segmented)
        }
        Stepper("\(target.instruments[quadrant.instrument]) track channel: \(RowLabels.channel(model.preset.global.trackChannels[quadrant.instrument]))",
                value: $model.preset.global.trackChannels[quadrant.instrument], in: 0...16)
        Text("Sends note \(trigger.note) on \(RowLabels.channel(trigger.channel)) (Rytm MIDI CONFIG › CHANNELS must match).")
            .font(.caption).foregroundStyle(.secondary)
        Toggle("Pressure roll", isOn: binding(\.roll))
        Text("Hit, keep the hand on the pad and press: 1/16 repeats at \(Int(AppConstants.Roll.bpm)) BPM, pressure sets "
             + "their level; lift to stop. A tap or a hard short hit stays one hit. Needs pressure from the pad (WRITE TO PAD).")
            .font(.caption).foregroundStyle(.secondary)
    }

    // MARK: modulation

    @ViewBuilder private func slotFields(_ s: Int) -> some View {
        let slot = quadrant.mods[s]
        let param = model.catalog.byId[slot.dest]
        Picker("Quadrant", selection: Binding(get: { id.quadrant }, set: { model.move(id, to: $0) })) {
            ForEach(0..<4, id: \.self) { Text(MappingConstants.quadrantLetters[$0]).tag($0) }
        }.pickerStyle(.segmented)
        Picker("BopPad", selection: slotBinding(\.source)) {
            ForEach(RowLabels.elements, id: \.self) { Text(RowLabels.element($0)).tag($0) }
        }
        if param?.scope == .track { trackPicker } else {
            LabeledContent("Track", value: param.map { $0.scope == .fx ? "FX track" : $0.scope == .perf ? "Performance" : target.label } ?? "–")
        }
        parameterMenu(slot, param)
        let range = model.list.routing.destination(model.preset, id.quadrant, slot)?.range ?? 0...127
        Stepper("Min \(slot.min)", value: slotBinding(\.min), in: range)
        Stepper("Max \(slot.max)", value: slotBinding(\.max), in: range)
        Picker("Curve", selection: slotBinding(\.curve)) {
            ForEach(Curve.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented)
        Toggle("Invert", isOn: slotBinding(\.invert))
    }

    /// Parameters by section (TRIG, SYNTH, SAMPLE, FILTER, AMP, LFO, FX, PERF), each with its message and where it
    /// lands: the loaded machine's slot, the quadrant's track, the FX track or the PERF channel.
    private func parameterMenu(_ slot: ModSlot, _ param: Param?) -> some View {
        let groups = Dictionary(grouping: target.db.params) { RowLabels.group($0.category) }
        let order = RowLabels.groupOrder.filter { groups[$0] != nil }
        return LabeledContent("Parameter") {
            Menu(param.map { "\(RowLabels.group($0.category))  \($0.name)" } ?? "Choose…") {
                ForEach(order, id: \.self) { group in
                    Menu(group) {
                        ForEach(groups[group] ?? [], id: \.id) { p in
                            Button("\(p.name)   \(RowLabels.message(p.encoding)) · \(RowLabels.scopeTag(p))") {
                                model.preset = model.list.setParameter(model.preset, id, p.id)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: shared

    private var trackPicker: some View {
        let current = id.slot.flatMap { model.list.trackIndex(model.preset, id.quadrant, quadrant.mods[$0]) } ?? quadrant.instrument
        return Picker("Track", selection: Binding(get: { current },
                                                   set: { model.preset = model.list.setTrack(model.preset, id, $0) })) {
            ForEach(target.instruments.indices, id: \.self) { i in
                let ch = model.preset.global.trackChannels[i]
                Text(id.slot != nil && ch == 0 ? "\(target.instruments[i]) (channel OFF)" : target.instruments[i]).tag(i)
            }
        }
    }

    private func binding<T>(_ path: WritableKeyPath<Quadrant, T>) -> Binding<T> {
        Binding(get: { model.preset.quadrants[id.quadrant][keyPath: path] },
                set: { model.preset.quadrants[id.quadrant][keyPath: path] = $0 })
    }

    private func slotBinding<T>(_ path: WritableKeyPath<ModSlot, T>) -> Binding<T> {
        Binding(get: { model.preset.quadrants[id.quadrant].mods[id.slot ?? 0][keyPath: path] },
                set: { value in model.preset = model.list.editSlot(model.preset, id) { $0[keyPath: path] = value } })
    }
}
