import SwiftUI

/// TRIGGER: how each physical quadrant responds. The round pad (click, or strike with Select on hit) picks the
/// quadrant; its live input, what it plays (SOUND), how it responds (RESPONSE: the pressure roll) and its mapping
/// rows are shown beside it. Edits that change the sound audition it at once.
struct TriggerTab: View {
    @ObservedObject var model: AppModel
    @State private var padSheet = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ScrollView { side }
                    .frame(width: Layout.side)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .background(Theme.rowAlt)
                Rectangle().fill(Theme.border).frame(width: 1)
                detail
            }
            Rectangle().fill(Theme.border).frame(height: 1)
            FooterBar(model: model) { padSheet = true }
        }
        .sheet(isPresented: $padSheet) { PadLibrarySheet(model: model) }
    }

    private var side: some View {
        VStack(alignment: .leading, spacing: 12) {
            Title("PAD · CLICK A QUADRANT")
            PadCircle(model: model, size: Layout.pad).frame(maxWidth: .infinity)
            Toggle(isOn: $model.selectOnHit) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Select on hit").font(Theme.font(13, .bold))
                    Text("Striking a quadrant on the pad selects it").font(Theme.font(11)).foregroundStyle(Theme.dim)
                }
            }
            .toggleStyle(.switch)
            LiveReadout(model: model, q: model.selected)
        }
        .padding(16)
    }

    private var detail: some View {
        let q = model.selected, name = PadCircle.targetName(model, q)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(MappingConstants.quadrantLetters[q]).font(Theme.font(30, .black)).foregroundStyle(Theme.quadrant(q))
                Text(name.0).font(Theme.font(22, .black))
                if !name.1.isEmpty { Text(name.1).font(Theme.font(13)).foregroundStyle(Theme.dim) }
                Spacer()
                Button("▶ AUDITION") { model.audition(q) }.buttonStyle(FlatButtonStyle())
                    .help("Play this quadrant's sound once (edits to what it plays audition by themselves)")
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            HStack(alignment: .top, spacing: 12) {
                Card("SOUND") {
                    RowEditor(model: model, id: RowID(quadrant: q, slot: nil), inline: true)
                    if model.preset.target == .dthing { DThingNotes(model: model) }
                }
                Card("RESPONSE · PRESSURE ROLL") { ResponseEditor(model: model, q: q) }
            }
            .padding(.horizontal, 16)
            .fixedSize(horizontal: false, vertical: true)
            Title("MAPPINGS OF \(MappingConstants.quadrantLetters[q])").padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 6)
            MappingTable(model: model, quadrant: q)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    enum Layout {
        static let side: CGFloat = 310
        static let pad: CGFloat = 250
    }
}

/// A titled panel.
struct Card<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Title(title)
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.row)
    }
}

/// The selected quadrant's live input: last strike velocity (kept readable), continuous pressure, radius when the
/// pad's preset sends it, and whether the last strike stayed one hit or rolled.
struct LiveReadout: View {
    @ObservedObject var model: AppModel
    let q: Int

    private var live: LiveSnapshot { model.live }
    private var color: Color { Theme.quadrant(q) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Title("LIVE · \(MappingConstants.quadrantLetters[q])")
            strike
            gauge("PRESSURE", live.held[q] ? live.sources[q].pressure : 0, available: sends(.pressure),
                  threshold: model.preset.quadrants[q].roll ? model.preset.quadrants[q].rollThreshold : nil)
            gauge("RADIUS", live.held[q] ? live.sources[q].radius : 0, available: sends(.radius), threshold: nil)
            Text(state).font(Theme.font(12, .bold)).foregroundStyle(live.rolling[q] ? Theme.text : Theme.dim)
        }
        .padding(12)
        .background(Theme.row)
    }

    private var strike: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("STRIKE").font(Theme.font(10, .bold)).tracking(1).foregroundStyle(Theme.dim).frame(width: 64, alignment: .leading)
            Text(live.strikeCount[q] > 0 ? "\(live.strikeVelocity[q])" : "—")
                .font(Theme.font(34, .black)).monospacedDigit()
                .foregroundStyle(live.strikeIsFresh(q) ? Theme.text : Theme.dim)
            MeterView(value: Double(live.strikeVelocity[q]) / 127, color: live.strikeIsFresh(q) ? color : Theme.faint, segments: 10)
        }
        .help("Velocity of the last strike; it stays bright for \(Int(AppConstants.Timing.strikeReadSeconds)) s, then dims")
    }

    private func gauge(_ label: String, _ value: Double, available: Bool, threshold: Double?) -> some View {
        HStack(spacing: 10) {
            Text(label).font(Theme.font(10, .bold)).tracking(1).foregroundStyle(Theme.dim).frame(width: 64, alignment: .leading)
            if available {
                PressureBar(value: value, color: color, threshold: threshold)
                Text("\(Int((value * 100).rounded()))").font(Theme.mono(11)).frame(width: 26, alignment: .trailing)
            } else {
                Text("not sent by the pad's MIDI preset").font(Theme.font(11)).foregroundStyle(Theme.faint)
            }
        }
    }

    /// True when the active preset reads this gesture from the pad (pressure also arrives as aftertouch).
    private func sends(_ source: ModSource) -> Bool {
        let input = model.preset.global.input
        if source == .pressure && (input.acceptChannelPressure || input.acceptPolyPressure) { return true }
        return input[source].type != .none
    }

    private var state: String {
        if live.rolling[q] { return "● ROLLING  ×\(live.rollRepeats[q])" }
        if live.held[q] { return "HELD — no roll yet" }
        guard live.strikeCount[q] > 0 else { return "Strike the pad (or use TEST below)" }
        return live.rollRepeats[q] == 0 ? "Last strike: one hit" : "Last strike: rolled ×\(live.rollRepeats[q])"
    }
}

/// The selected quadrant's pressure roll and the tap/hold tests.
struct ResponseEditor: View {
    @ObservedObject var model: AppModel
    let q: Int

    private var quad: Quadrant { model.preset.quadrants[q] }
    private var stepMs: Int { Int((60_000 / model.preset.tempo / AppConstants.Roll.stepsPerBeat).rounded()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Roll while pressed", isOn: field(\.roll))
            if model.preset.target != .rytm {
                Text("Rolls repeat Rytm notes; a D-Thing kit plays each strike once.").font(Theme.font(11)).foregroundStyle(Theme.warning)
            }
            Group {
                LabeledContent("Threshold") {
                    HStack {
                        Slider(value: field(\.rollThreshold), in: AppConstants.Roll.thresholdRange)
                        Text("\(Int((quad.rollThreshold * 100).rounded()))%").font(Theme.mono(11)).frame(width: 36, alignment: .trailing)
                    }
                }
                PressureBar(value: model.live.held[q] ? model.live.sources[q].pressure : 0, color: Theme.quadrant(q),
                            threshold: quad.rollThreshold, height: 8)
                LabeledContent("Hold first") {
                    HStack {
                        Slider(value: holdBinding, in: Double(AppConstants.Roll.holdMsRange.lowerBound)...Double(AppConstants.Roll.holdMsRange.upperBound),
                               step: 10)
                        Text("\(quad.rollHoldMs) ms").font(Theme.mono(11)).frame(width: 52, alignment: .trailing)
                    }
                }
                Text("A strike is one hit. Only a hold longer than \(quad.rollHoldMs) ms pressed past " +
                     "\(Int((quad.rollThreshold * 100).rounded()))% rolls: 1/16 repeats (\(stepMs) ms at \(Int(model.preset.tempo)) BPM), " +
                     "pressure sets their level; ease off or lift to stop. Needs pressure from the pad (WRITE TO PAD).")
                    .font(Theme.font(11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
            .disabled(!quad.roll)
            HStack(spacing: 8) {
                Button("TEST TAP") { model.play(.tap(velocity: AppConstants.Audition.velocity), on: q) }
                    .buttonStyle(FlatButtonStyle())
                    .help("A hard tap: strike + short pressure spike, released after \(Int(AppConstants.Timing.tapSeconds * 1000)) ms")
                Button("TEST HOLD") {
                    model.play(.hold(velocity: AppConstants.Audition.holdVelocity, pressure: AppConstants.Audition.holdPressure), on: q)
                }
                .buttonStyle(FlatButtonStyle())
                .help("A deliberate hold: strike, pressure ramping to \(Int(AppConstants.Audition.holdPressure * 100))%, " +
                      "released after \(AppConstants.Timing.holdSeconds) s")
            }
        }
    }

    private func field<T>(_ path: WritableKeyPath<Quadrant, T>) -> Binding<T> {
        Binding(get: { model.preset.quadrants[q][keyPath: path] }, set: { model.preset.quadrants[q][keyPath: path] = $0 })
    }

    private var holdBinding: Binding<Double> {
        Binding(get: { Double(quad.rollHoldMs) }, set: { model.preset.quadrants[q].rollHoldMs = Int($0.rounded()) })
    }
}

/// What the D-Thing must be set to for the active kit's functions, and why unavailable ones are.
struct DThingNotes: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let actions = MappingConstants.performanceOrder.compactMap { q in model.target.action(model.preset.quadrants[q].action).map { (q, $0) } }
        let needs = Array(Set(actions.compactMap { $0.1.needs.map(DThingNotes.condition) })).sorted()
        VStack(alignment: .leading, spacing: 4) {
            ForEach(needs, id: \.self) { Text("• Needs " + $0).font(Theme.font(11)).foregroundStyle(Theme.dim) }
            if actions.contains(where: { !$0.1.isAvailable }) {
                Text("Unavailable: the DFAM has no MIDI path to these.").font(Theme.font(11)).foregroundStyle(Theme.warning)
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

/// The former BOPPAD page as a sheet: stored pad slots, the edit buffer and the kit library.
struct PadLibrarySheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Title("PAD & LIBRARY")
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
            BopPadTab(model: model)
        }
        .frame(width: 1000, height: 600)
        .background(Theme.window)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
    }
}
