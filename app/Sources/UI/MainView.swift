import SwiftUI

/// The AVO BOP window: one compact top bar, then TRIGGER or PLAYING. Both tabs only read the model's one live
/// snapshot and call the model; neither owns MIDI or the engine, so switching tabs never touches what is sounding.
struct MainView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            TopBar(model: model)
            Rectangle().fill(Theme.border).frame(height: 1)
            switch model.tab {
            case .trigger: TriggerTab(model: model)
            case .playing: PlayingTab(model: model)
            case .expression: ExpressionTab(model: model)
            case .sound: SoundTab(model: model, sound: model.sound)
            }
        }
        .background(Theme.window)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
    }
}

/// Tabs, kit, tempo, SAVE and the ports, in one row.
struct TopBar: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 14) {
            Text("AVO BOP").font(Theme.font(15, .black)).tracking(2)
            tabs
            Rectangle().fill(Theme.border).frame(width: 1, height: 22)
            kitMenu
            tempo
            Button("SAVE") { model.save() }
                .buttonStyle(FlatButtonStyle(fill: model.dirty ? Theme.send : .clear, stroke: model.dirty ? Theme.send : Theme.faint))
                .keyboardShortcut("s", modifiers: .command)
                .help("Save the active kit (with its tempo and rolls) to ~/Documents/AVO BOP/Presets")
            Spacer(minLength: 8)
            StatusDot(label: "BopPad", connected: model.midi.padConnected)
            outputMenu
            Text("SLOT").font(Theme.font(10, .bold)).tracking(1).foregroundStyle(Theme.dim)
            Text(model.padSlotText).font(Theme.font(12, .bold))
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
        .background(Theme.rowAlt)
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                Button { model.tab = tab } label: {
                    Text(tab.rawValue).font(Theme.font(12, .bold)).tracking(1.5).fixedSize()
                        .foregroundStyle(model.tab == tab ? Theme.window : Theme.dim)
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(model.tab == tab ? Theme.text : Theme.cell)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var kitMenu: some View {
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
            // one Text: a macOS menu label draws only the first view of a stack
            (Text("KIT  ").font(Theme.font(10, .bold)).foregroundColor(Theme.dim)
                + Text(model.preset.name + (model.dirty ? " •" : "")).font(Theme.font(12, .bold)))
                .lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .frame(maxWidth: 240)
        .fixedSize(horizontal: false, vertical: true)
        .help("Switch kit (software preset): routing changes at once, held notes end first")
    }

    private var tempo: some View {
        HStack(spacing: 4) {
            Text("TEMPO").font(Theme.font(10, .bold)).tracking(1).foregroundStyle(Theme.dim)
            TextField("BPM", value: tempoBinding, format: .number.precision(.fractionLength(0)))
                .textFieldStyle(.plain).font(Theme.font(13, .bold)).multilineTextAlignment(.trailing)
                .frame(width: 34).padding(.horizontal, 4).padding(.vertical, 3).background(Theme.cell)
            Stepper("", value: tempoBinding, in: AppConstants.Roll.tempoRange, step: 1).labelsHidden()
        }
        .help("BPM the pressure rolls repeat against")
    }

    private var tempoBinding: Binding<Double> {
        Binding(get: { model.preset.tempo },
                set: { model.preset.tempo = clamp($0.rounded(), AppConstants.Roll.tempoRange.lowerBound, AppConstants.Roll.tempoRange.upperBound) })
    }

    private var outputMenu: some View {
        HStack(spacing: 6) {
            StatusDot(label: outputLabel, connected: model.midi.output != nil,
                      detail: model.midi.output == nil ? "not connected" : nil)
            Menu {
                Button("Automatic for \(model.target.label)" + (model.preset.destination.isEmpty ? "  ✓" : "")) { model.chooseOutput(nil) }
                Divider()
                ForEach(model.midi.destinations.filter { !$0.name.lowercased().contains(MidiNames.padMatch) }) { port in
                    Button(port.name + (port.name == model.preset.destination ? "  ✓" : "")) { model.chooseOutput(port.name) }
                }
            } label: {
                Text("OUT").font(Theme.font(10, .bold)).tracking(1)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .help(model.midi.output.map { "Sending to \($0) (SAVE makes this kit remember its output)" }
              ?? "No output: pick one, or connect the \(model.target.label)")
    }

    private var outputLabel: String {
        guard let out = model.midi.output else { return model.target.label }
        if out.lowercased().contains(MidiNames.rytmMatch) { return "Rytm" }
        return out == MidiNames.companionIn ? "D-Thing Companion" : out
    }
}

/// A preset's mapping rows (all, or one quadrant's): BopPad on the left, the device on the right.
struct MappingTable: View {
    @ObservedObject var model: AppModel
    /// Only this quadrant's rows; nil = every row.
    var quadrant: Int?

    var body: some View {
        VStack(spacing: 0) {
            ColumnHeader(targetLabel: model.preset.target == .rytm ? "ANALOG RYTM MKII" : "D-THING")
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        MappingRowView(row: row, meter: model.live.meter(row.quadrant, row.element),
                                       flash: model.live.flash(row.id), lastSent: model.live.flashes[row.id],
                                       striped: index % 2 == 1,
                                       onEdit: { model.editing = row.id }, onRemove: { model.remove(row.id) })
                            .popover(isPresented: editorShown(row.id), arrowEdge: .leading) {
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

    private var rows: [MappingRow] { model.rows.filter { quadrant == nil || $0.quadrant == quadrant } }

    private func editorShown(_ id: RowID) -> Binding<Bool> {
        Binding(get: { model.editing == id }, set: { if !$0 && model.editing == id { model.editing = nil } })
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
                       "(give each quadrant its own channel in its trigger, then WRITE TO PAD).")
        }
        return out
    }
}

/// TRIGGER's bottom row: kit name, + ADD MAPPING, the last message, PAD & LIBRARY, WRITE TO PAD.
struct FooterBar: View {
    @ObservedObject var model: AppModel
    let openPad: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            TextField("Kit name", text: $model.preset.name)
                .textFieldStyle(.plain).font(Theme.font(13))
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(Theme.cell)
                .frame(width: 200)
            Button("+ ADD MAPPING") { model.addMapping() }.buttonStyle(FlatButtonStyle())
            Text(model.message).font(Theme.font(12)).foregroundStyle(Theme.dim).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("PAD & LIBRARY…") { openPad() }.buttonStyle(FlatButtonStyle())
                .help("The BopPad's stored slots (SELECT / STORE), what it sends now, and every kit file (IMPORT / EXPORT)")
            Button("WRITE TO PAD") { model.writeToPad() }
                .buttonStyle(FlatButtonStyle(stroke: model.midi.padConnected ? Theme.dim : Theme.faint))
                .help("Make the pad send what these rows expect: live edits to its edit buffer, never stored in a slot " +
                      "(PAD & LIBRARY › STORE stores a slot)")
        }
        .padding(.horizontal, 16)
        .frame(height: 54)
    }
}
