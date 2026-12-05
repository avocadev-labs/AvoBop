import AppKit
import SwiftUI

/// BOPPAD: the pad's four stored slots (SELECT = Program Change, STORE = an explicitly confirmed write), what the pad
/// sends now, and the software preset library (SWITCH, IMPORT, EXPORT).
struct BopPadTab: View {
    @ObservedObject var model: AppModel
    @State private var storeSlot: Int?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                hardware
                slots
                editBuffer
                PresetLibraryList(model: model)
            }
            .padding(16)
        }
        .alert("Store in pad slot \(storeSlot ?? 0)?", isPresented: Binding(get: { storeSlot != nil }, set: { if !$0 { storeSlot = nil } })) {
            Button("Store", role: .destructive) { if let s = storeSlot { model.storeToPadSlot(s) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This overwrites what slot \(storeSlot ?? 0) holds on the BopPad with the pad's current settings, matched to " +
                 "“\(model.preset.name)”. The old slot is saved to ~/Documents/AVO BOP/Backups first.")
        }
    }

    private var hardware: some View {
        HStack(spacing: 14) {
            Title("BOPPAD")
            StatusDot(label: model.midi.padConnected ? "connected" : "not connected", connected: model.midi.padConnected)
            if let fw = model.pad.firmware { Text("firmware \(fw)").font(Theme.font(12)).foregroundStyle(Theme.dim) }
            Spacer()
            Button("READ PAD") { model.readPad() }.buttonStyle(FlatButtonStyle())
                .help("Read the edit buffer and slots 1–4 (nothing is written)")
        }
    }

    private var slots: some View {
        VStack(alignment: .leading, spacing: 8) {
            Title("HARDWARE PRESETS · SLOTS 1–4")
            Text("SELECT switches the pad to a slot by Program Change (nothing is written). STORE overwrites a slot and asks first.")
                .font(Theme.font(11)).foregroundStyle(Theme.dim)
            HStack(alignment: .top, spacing: 10) {
                ForEach(Array(MappingConstants.hardwareSlots), id: \.self) { slotCard($0) }
            }
        }
    }

    private func slotCard(_ n: Int) -> some View {
        let fields = model.pad.slots[n - 1], on = model.pad.matchingSlot == n
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("SLOT \(n)").font(Theme.font(13, .black))
                Spacer()
                if on { Text("ACTIVE").font(Theme.font(10, .bold)).foregroundStyle(Theme.connected) }
                if model.slotRequest == n { Text("…").font(Theme.font(12, .bold)) }
            }
            Text(fields.map { PadFields.name($0).isEmpty ? "(no name)" : PadFields.name($0) } ?? "not read")
                .font(Theme.font(12)).foregroundStyle(Theme.dim).lineLimit(1)
            if let fields { QuadrantLines(fields: fields) }
            HStack(spacing: 6) {
                Button("SELECT") { model.selectPadSlot(n) }.buttonStyle(FlatButtonStyle())
                Button("STORE…") { storeSlot = n }.buttonStyle(FlatButtonStyle(stroke: Theme.faint))
                    .disabled(!model.midi.padConnected || model.pad.editBuffer == nil)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(on ? Theme.cell : Theme.row)
        .overlay(Rectangle().stroke(on ? Theme.connected : .clear, lineWidth: 1))
    }

    private var editBuffer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Title("WHAT THE PAD SENDS NOW (EDIT BUFFER)")
                Text(model.padSlotText == "edited" ? "edited — matches no stored slot" : "")
                    .font(Theme.font(11)).foregroundStyle(Theme.warning)
            }
            if let fields = model.pad.editBuffer { QuadrantLines(fields: fields) } else {
                Text("Not read yet").font(Theme.font(12)).foregroundStyle(Theme.dim)
            }
        }
    }
}

/// One line per quadrant in play order C, D, A, B: notes, channel and modlines, in the quadrant's colour.
struct QuadrantLines: View {
    let fields: [Int]

    var body: some View {
        let lines = PadState.summary(fields)
        VStack(alignment: .leading, spacing: 2) {
            ForEach(MappingConstants.performanceOrder, id: \.self) { q in
                Text(lines[q].replacingOccurrences(of: "  modline1 off", with: ""))
                    .font(Theme.mono(11)).foregroundStyle(Theme.quadrant(q)).lineLimit(1).truncationMode(.tail)
            }
        }
    }
}

/// The software presets: every built-in and saved file, with SWITCH, and IMPORT / EXPORT.
struct PresetLibraryList: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Title("SOFTWARE PRESETS")
                Spacer()
                Button("IMPORT…") { importFile() }.buttonStyle(FlatButtonStyle())
                Button("EXPORT ACTIVE…") { exportFile() }.buttonStyle(FlatButtonStyle())
                Button("SHOW FOLDER") { NSWorkspace.shared.open(AppConstants.presetsFolder) }.buttonStyle(FlatButtonStyle())
            }
            Text("Software presets live in AVO BOP; their routing needs AVO BOP running. SWITCH changes the routing only.")
                .font(Theme.font(11)).foregroundStyle(Theme.dim)
            ForEach(model.entries) { e in
                HStack(spacing: 12) {
                    Circle().fill(e.id == model.activeId ? Theme.connected : Theme.faint).frame(width: 8, height: 8)
                    Text(e.name).font(Theme.font(13, e.id == model.activeId ? .bold : .regular)).frame(width: 260, alignment: .leading)
                    Text(e.target == .rytm ? "ANALOG RYTM" : "D-THING").font(Theme.font(10, .bold)).foregroundStyle(Theme.dim)
                        .frame(width: 90, alignment: .leading)
                    Text(e.url?.lastPathComponent ?? "built-in").font(Theme.font(11)).foregroundStyle(Theme.dim).lineLimit(1)
                    Text(e.preset.hardwareSlot > 0 ? "pad slot \(e.preset.hardwareSlot)" : "").font(Theme.font(11)).foregroundStyle(Theme.dim)
                    Spacer()
                    if model.isEdited(e.id) { Text("edited").font(Theme.font(11)).foregroundStyle(Theme.dim) }
                    Button("SWITCH") { model.switchTo(e.id) }.buttonStyle(FlatButtonStyle()).disabled(e.id == model.activeId)
                    if let url = e.url {
                        Button("LOAD") { model.load(url) }.buttonStyle(FlatButtonStyle(stroke: Theme.faint))
                            .help("Read the file again, discarding unsaved edits of this preset")
                    }
                }
                .padding(.horizontal, 10).frame(height: 34)
                .background(e.id == model.activeId ? Theme.cell : Theme.row)
            }
        }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url { model.importPreset(url) }
    }

    private func exportFile() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = PresetStore.fileName(model.preset.name)
        if panel.runModal() == .OK, let url = panel.url { model.exportPreset(to: url) }
    }
}

/// A section title in the editor's small caps.
struct Title: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(Theme.font(11, .bold)).tracking(1.5).foregroundStyle(Theme.dim)
    }
}
