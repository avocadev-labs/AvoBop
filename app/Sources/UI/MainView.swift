import SwiftUI

/// The AVO BOP window: header, the BOPPAD / ANALOG RYTM / D-THING tabs, footer.
struct MainView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HeaderBar(model: model)
            Rectangle().fill(Theme.border).frame(height: 1)
            TabBar(model: model)
            Rectangle().fill(Theme.border).frame(height: 1)
            switch model.tab {
            case .boppad: BopPadTab(model: model)
            case .rytm: DeviceTab(model: model, target: .rytm)
            case .dthing: DeviceTab(model: model, target: .dthing)
            }
            Rectangle().fill(Theme.border).frame(height: 1)
            FooterBar(model: model)
        }
        .background(Theme.window)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
    }
}

/// The active preset's mappings: one row per mapping, BopPad on the left, the device on the right.
struct MappingTable: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            ColumnHeader(targetLabel: model.preset.target == .rytm ? "ANALOG RYTM MKII" : "D-THING")
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                        MappingRowView(row: row, meter: model.live.meter(row.quadrant, row.element),
                                       flash: model.live.flash(row.id), lastSent: model.live.flashes[row.id],
                                       striped: index % 2 == 1,
                                       onEdit: { model.padEditing = nil; model.editing = row.id }, onRemove: { model.remove(row.id) })
                            .popover(isPresented: editorShown(row.id), arrowEdge: .trailing) {
                                RowEditor(model: model, id: row.id)
                            }
                            .padding(.top, row.isTrigger && index > 0 ? 6 : 0)
                    }
                }
                .padding(.bottom, 8)
            }
            WarningStrip(model: model)
        }
    }

    private func editorShown(_ id: RowID) -> Binding<Bool> {
        Binding(get: { model.editing == id }, set: { if !$0 && model.editing == id { model.editing = nil } })
    }
}

/// The three tabs, with the active software preset and the pad slot on the right.
struct TabBar: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                Button { model.tab = tab } label: {
                    Text(tab.rawValue).font(Theme.font(12, .bold)).tracking(1.5)
                        .foregroundStyle(model.tab == tab ? Theme.text : Theme.dim)
                        .padding(.horizontal, 18).frame(height: 36)
                        .overlay(alignment: .bottom) { Rectangle().fill(model.tab == tab ? Theme.text : .clear).frame(height: 2) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            Text("ACTIVE").font(Theme.font(10, .bold)).tracking(1).foregroundStyle(Theme.dim)
            Text(model.preset.name + (model.dirty ? " •" : "")).font(Theme.font(12, .bold)).padding(.leading, 6)
            Text("PAD SLOT").font(Theme.font(10, .bold)).tracking(1).foregroundStyle(Theme.dim).padding(.leading, 18)
            Text(model.padSlotText).font(Theme.font(12, .bold)).padding(.leading, 6)
        }
        .padding(.horizontal, 8).padding(.trailing, 8)
        .background(Theme.rowAlt)
    }
}

/// Title, preset choice and the port status: "BopPad ●  Rytm ○ not connected".
struct HeaderBar: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 14) {
            Text("AVO BOP").font(Theme.font(20, .black)).tracking(3)
            presetMenu
            TextField("Preset name", text: $model.preset.name)
                .textFieldStyle(.plain).font(Theme.font(13))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Theme.cell)
                .frame(width: 210)
            if model.dirty { Text("edited").font(Theme.font(11)).foregroundStyle(Theme.dim) }
            Spacer()
            StatusDot(label: "BopPad", connected: model.midi.padConnected)
            outputMenu
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .background(Theme.window)
    }

    private var presetMenu: some View {
        Menu {
            ForEach(TargetID.allCases, id: \.self) { target in
                Section(target == .rytm ? "Analog Rytm" : "D-Thing") {
                    ForEach(model.entries(for: target)) { e in
                        Button(e.name + (e.id == model.activeId ? "  ✓" : "") + (model.isEdited(e.id) ? "  •" : "")) { model.switchTo(e.id) }
                    }
                }
            }
            Divider()
            Button("Refresh list") { model.reloadLibrary() }
        } label: {
            Text("PRESETS").font(Theme.font(11, .bold)).tracking(1)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("SWITCH to a software preset (routing changes at once, nothing is written to the pad)")
    }

    private var outputMenu: some View {
        HStack(spacing: 8) {
            StatusDot(label: outputLabel, connected: model.midi.output != nil,
                      detail: model.midi.output == nil ? "not connected" : nil)
            Menu {
                Button("Automatic for \(model.target.label)" + (model.preset.destination.isEmpty ? "  ✓" : "")) { model.chooseOutput(nil) }
                Divider()
                ForEach(model.midi.destinations.filter { !$0.name.lowercased().contains(MidiNames.padMatch) }) { port in
                    Button(port.name + (port.name == model.preset.destination ? "  ✓" : "")) { model.chooseOutput(port.name) }
                }
            } label: {
                Text("OUTPUT").font(Theme.font(11, .bold)).tracking(1)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .help(model.midi.output.map { "Sending to \($0) (SAVE makes this preset remember its output)" }
              ?? "No output: pick one, or connect the \(model.target.label)")
    }

    private var outputLabel: String {
        guard let out = model.midi.output else { return model.target.label }
        if out.lowercased().contains(MidiNames.rytmMatch) { return "Rytm" }
        return out == MidiNames.companionIn ? "D-Thing Companion" : out
    }
}

/// Problems that make rows silent: quadrants sharing a channel, gestures the pad does not send.
struct WarningStrip: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let lines = warnings
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(lines, id: \.self) { Text("⚠︎ " + $0) }
            }
            .font(Theme.font(12)).foregroundStyle(Theme.warning)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
    }

    private var warnings: [String] {
        var out: [String] = []
        let missing = PadMatch.missingSources(model.preset)
        if !missing.isEmpty {
            out.append("The pad does not send \(missing.map(RowLabels.element).joined(separator: ", ")) yet: press WRITE TO PAD.")
        }
        let shadowed = model.list.shadowedExpression(model.preset)
        if !shadowed.isEmpty {
            let letters = shadowed.map { MappingConstants.quadrantLetters[$0] }.joined(separator: ", ")
            out.append("\(letters) share a MIDI channel with an earlier quadrant: their pressure/radius rows never fire " +
                       "(give each quadrant its own channel in its trigger row, then WRITE TO PAD).")
        }
        return out
    }
}

/// "+ add mapping", the last message, WRITE TO PAD and SAVE.
struct FooterBar: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            Button("+ ADD MAPPING") { model.addMapping() }.buttonStyle(FlatButtonStyle())
            Text(model.message).font(Theme.font(12)).foregroundStyle(Theme.dim).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("WRITE TO PAD") { model.writeToPad() }
                .buttonStyle(FlatButtonStyle(stroke: model.midi.padConnected ? Theme.dim : Theme.faint))
                .help("Make the pad send what these rows expect: live edits to its edit buffer, never stored in a slot " +
                      "(BOPPAD › STORE stores a slot)")
            Button("SAVE") { model.save() }
                .buttonStyle(FlatButtonStyle(fill: model.dirty ? Theme.send : .clear))
                .keyboardShortcut("s", modifiers: .command)
                .help("Save the active preset to ~/Documents/AVO BOP/Presets (software only)")
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
    }
}
