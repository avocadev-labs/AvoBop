import SwiftUI

/// The AVO BOP window: one row per mapping, BopPad on the left, Rytm on the right.
struct MainView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HeaderBar(model: model)
            Rectangle().fill(Theme.border).frame(height: 1)
            ColumnHeader(targetLabel: model.preset.target == .rytm ? "ANALOG RYTM MKII" : "D-THING")
            rowList
            WarningStrip(model: model)
            Rectangle().fill(Theme.border).frame(height: 1)
            FooterBar(model: model)
        }
        .background(Theme.window)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
    }

    private var rowList: some View {
        ScrollView {
            LazyVStack(spacing: 1) {
                ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                    MappingRowView(row: row, meter: model.live.meter(row.quadrant, row.element),
                                   flash: model.live.flash(row.id), lastSent: model.live.flashes[row.id],
                                   striped: index % 2 == 1,
                                   onEdit: { model.editing = row.id }, onRemove: { model.remove(row.id) })
                        .popover(isPresented: editorShown(row.id), arrowEdge: .trailing) {
                            RowEditor(model: model, id: row.id)
                        }
                        .padding(.top, row.isTrigger && index > 0 ? 6 : 0)
                }
            }
            .padding(.bottom, 8)
        }
    }

    private func editorShown(_ id: RowID) -> Binding<Bool> {
        Binding(get: { model.editing == id }, set: { if !$0 && model.editing == id { model.editing = nil } })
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
                .frame(width: 170)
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
            ForEach(model.presetFiles, id: \.self) { url in
                Button(url.lastPathComponent.replacingOccurrences(of: AppConstants.presetExtension, with: "")) { model.load(url) }
            }
            Divider()
            Button("Refresh list") { model.reloadFileList() }
        } label: {
            Text("PRESETS").font(Theme.font(11, .bold)).tracking(1)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private var outputMenu: some View {
        HStack(spacing: 8) {
            StatusDot(label: outputLabel, connected: model.midi.output != nil,
                      detail: model.midi.output == nil ? "not connected" : nil)
            Menu {
                Button("Automatic (a port named “Rytm”)" + (model.chosenOutput == nil ? "  ✓" : "")) { model.chooseOutput(nil) }
                Divider()
                ForEach(model.midi.destinations) { port in
                    Button(port.name + (port.name == model.chosenOutput ? "  ✓" : "")) { model.chooseOutput(port.name) }
                }
            } label: {
                Text("OUTPUT").font(Theme.font(11, .bold)).tracking(1)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .help(model.midi.output.map { "Sending to \($0)" } ?? "No output: pick one, or connect the Rytm")
    }

    private var outputLabel: String {
        guard let out = model.midi.output else { return "Rytm" }
        return out.lowercased().contains(MidiNames.rytmMatch) ? "Rytm" : out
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
                .help("Make the pad send what these rows expect (live edits to its edit buffer, not stored in a slot)")
            Button("SAVE") { model.save() }
                .buttonStyle(FlatButtonStyle(fill: model.dirty ? Theme.send : .clear))
                .keyboardShortcut("s", modifiers: .command)
                .help("Save to ~/Documents/AVO BOP/Presets")
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
    }
}
