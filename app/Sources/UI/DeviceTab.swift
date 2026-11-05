import SwiftUI

/// ANALOG RYTM / D-THING: the device's presets (click = SWITCH), the round pad, and the active preset's mapping
/// table. When the active preset belongs to the other device the table stays hidden, so nothing suggests it plays.
struct DeviceTab: View {
    @ObservedObject var model: AppModel
    let target: TargetID

    private var isActive: Bool { model.preset.target == target }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView { side }
                .frame(width: Layout.side)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Theme.rowAlt)
            Rectangle().fill(Theme.border).frame(width: 1)
            if isActive { MappingTable(model: model) } else { inactive }
        }
    }

    private var side: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PRESETS · CLICK TO SWITCH").font(Theme.font(10, .bold)).tracking(1).foregroundStyle(Theme.dim)
            ForEach(model.entries(for: target)) { entry in presetButton(entry) }
            Spacer(minLength: 6)
            PadCircle(model: model, active: isActive, size: Layout.pad)
                .frame(maxWidth: .infinity)
            Text("Play order  C → D → A → B").font(Theme.font(11)).foregroundStyle(Theme.dim)
                .frame(maxWidth: .infinity)
            if target == .dthing && isActive { DThingNotes(model: model) }
        }
        .padding(16)
    }

    private func presetButton(_ entry: PresetEntry) -> some View {
        let on = entry.id == model.activeId
        return Button { model.switchTo(entry.id) } label: {
            HStack(spacing: 8) {
                Circle().fill(on ? Theme.connected : Theme.faint).frame(width: 8, height: 8)
                Text(entry.name).font(Theme.font(13, on ? .bold : .regular)).lineLimit(1)
                Spacer()
                if model.isEdited(entry.id) { Text("edited").font(Theme.font(10)).foregroundStyle(Theme.dim) }
                if entry.preset.hardwareSlot > 0 { Text("PAD \(entry.preset.hardwareSlot)").font(Theme.font(10, .bold)).foregroundStyle(Theme.dim) }
                if !entry.builtIn { Text("USER").font(Theme.font(9, .bold)).foregroundStyle(Theme.dim) }
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background(on ? Theme.cell : Theme.row)
            .overlay(Rectangle().stroke(on ? Theme.text : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("SWITCH: \(entry.name) becomes the active routing at once" +
              (entry.preset.hardwareSlot > 0 ? " and the pad selects its slot \(entry.preset.hardwareSlot) (no write)" : "; the pad is not touched"))
    }

    private var inactive: some View {
        VStack(spacing: 8) {
            Text("Active preset: \(model.preset.name)").font(Theme.font(15, .bold))
            Text("Click a \(target == .rytm ? "Rytm" : "D-THING") preset on the left to switch the BopPad's routing to the " +
                 "\(target == .rytm ? "Analog Rytm" : "D-Thing").")
                .font(Theme.font(12)).foregroundStyle(Theme.dim)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    enum Layout {
        static let side: CGFloat = 300
        static let pad: CGFloat = 230
    }
}

/// What the D-Thing must be set to for the active preset's functions, and why unavailable ones are.
struct DThingNotes: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let actions = MappingConstants.performanceOrder.compactMap { q in model.target.action(model.preset.quadrants[q].action).map { (q, $0) } }
        let needs = Array(Set(actions.compactMap { $0.1.needs.map(DThingNotes.condition) })).sorted()
        VStack(alignment: .leading, spacing: 4) {
            ForEach(needs, id: \.self) { Text("• Needs " + $0).font(Theme.font(11)).foregroundStyle(Theme.dim) }
            if actions.contains(where: { !$0.1.isAvailable }) {
                Text("Unavailable: the DFAM has no MIDI path to these. Click a wedge for the suggested implementation.")
                    .font(Theme.font(11)).foregroundStyle(Theme.warning)
            }
            Text(model.midi.output == MidiNames.companionIn
                 ? "Via D-Thing Companion: Run/Stop drive its own transport and clock."
                 : "Direct to the unit: Run and Reset need a MIDI clock from somewhere (Companion SYNC CLK or Live).")
                .font(Theme.font(11)).foregroundStyle(Theme.dim)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The setting part of a `needs` text ("the D-Thing's MIDI Mode menu item selected; …" → its first clause).
    static func condition(_ needs: String) -> String {
        String(needs.split(separator: ";")[0]).replacingOccurrences(of: "the D-Thing's ", with: "")
    }
}
