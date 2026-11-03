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
                Button("Done") { model.editing = nil }.keyboardShortcut(.defaultAction)
            }
            if let s = id.slot { slotFields(s) } else { triggerFields }
        }
        .padding(16)
        .frame(width: 380)
    }

    // MARK: trigger

    @ViewBuilder private var triggerFields: some View {
        trackPicker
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

    private func parameterMenu(_ slot: ModSlot, _ param: Param?) -> some View {
        let groups = Dictionary(grouping: target.db.params, by: \.category)
        let order = target.db.params.map(\.category).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return LabeledContent("Parameter") {
            Menu(param.map { "\(RowLabels.section($0.category))  \($0.name)" } ?? "Choose…") {
                ForEach(order, id: \.self) { category in
                    Menu(category) {
                        ForEach(groups[category] ?? [], id: \.id) { p in
                            Button("\(p.name)   \(RowLabels.message(p.encoding))") {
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
