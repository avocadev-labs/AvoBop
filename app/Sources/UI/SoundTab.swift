import SwiftUI

/// SOUND (D20): listens to an audio input (the Rytm's return on the interface) and shows, for every strike, whether
/// sound came back and how long after the note left. Tiles in the pad's layout (D A / C B), a level meter, a log.
struct SoundTab: View {
    @ObservedObject var model: AppModel
    @ObservedObject var sound: SoundDetector

    var body: some View {
        VStack(spacing: 0) {
            SoundControls(sound: sound)
            Rectangle().fill(Theme.border).frame(height: 1)
            LevelMeter(levelDb: sound.listening ? sound.check.levelDb : SoundCheck.floorDb,
                       thresholdDb: sound.check.settings.thresholdDb)
                .padding(.horizontal, 16).padding(.vertical, 10)
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 12) {
                    ForEach(PlayingTab.layout, id: \.self) { row in
                        HStack(spacing: 12) {
                            ForEach(row, id: \.self) { q in SoundTile(model: model, sound: sound, q: q) }
                        }
                    }
                }
                SoundLog(sound: sound).frame(width: 330)
            }
            .padding([.horizontal, .bottom], 12)
        }
        .onAppear { sound.refreshDevices() }
    }
}

/// LISTEN, input, channel, threshold, window, RESET.
private struct SoundControls: View {
    @ObservedObject var sound: SoundDetector

    var body: some View {
        HStack(spacing: 14) {
            Button(sound.enabled ? "LISTENING" : "LISTEN") { sound.enabled.toggle() }
                .buttonStyle(FlatButtonStyle(fill: sound.listening ? Theme.connected.opacity(0.35) : .clear,
                                             stroke: sound.enabled ? Theme.connected : Theme.dim))
                .help("Record the chosen input and check every strike for sound")
            label("INPUT")
            Menu {
                Button("System default input" + (sound.deviceUID.isEmpty ? "  ✓" : "")) { sound.deviceUID = "" }
                Divider()
                ForEach(sound.devices) { d in
                    Button("\(d.name)  (\(d.channels) ch)" + (d.uid == sound.deviceUID ? "  ✓" : "")) { sound.deviceUID = d.uid }
                }
            } label: {
                Text(sound.device?.name ?? "none").font(Theme.font(12, .bold)).lineLimit(1)
            }
            .menuStyle(.borderlessButton).frame(maxWidth: 220).fixedSize(horizontal: false, vertical: true)
            label("CH")
            Menu {
                Button("ALL (loudest)" + (sound.channel == 0 ? "  ✓" : "")) { sound.channel = 0 }
                ForEach(1..<((sound.device?.channels ?? 0) + 1), id: \.self) { ch in
                    Button("\(ch)" + (sound.channel == ch ? "  ✓" : "")) { sound.channel = ch }
                }
            } label: {
                Text(sound.channel == 0 ? "ALL" : "\(sound.channel)").font(Theme.font(12, .bold))
            }
            .menuStyle(.borderlessButton).fixedSize()
            .help("The input channel the instrument comes back on (ALL = the loudest channel)")
            stepper("THRESHOLD", "\(Int(sound.thresholdDb)) dB", $sound.thresholdDb, AppConstants.SoundCheck.thresholdRange, 1)
                .help("A sound must reach this level to count")
            stepper("WINDOW", "\(Int(sound.windowMs)) ms", $sound.windowMs, AppConstants.SoundCheck.windowMsRange, 10)
                .help("How long after a strike its sound may start")
            Button("RESET") { sound.reset() }.buttonStyle(FlatButtonStyle())
            Text(sound.problem).font(Theme.font(12)).foregroundStyle(Theme.warning).lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
    }

    private func label(_ text: String) -> some View {
        Text(text).font(Theme.font(10, .bold)).tracking(1).foregroundStyle(Theme.dim)
    }

    private func stepper(_ title: String, _ value: String, _ binding: Binding<Double>, _ range: ClosedRange<Double>,
                         _ step: Double) -> some View {
        HStack(spacing: 4) {
            label(title)
            Text(value).font(Theme.font(13, .bold)).monospacedDigit().frame(width: 58, alignment: .trailing)
            Stepper("", value: binding, in: range, step: step).labelsHidden()
        }
    }
}

/// Input level in dBFS with the threshold marked.
private struct LevelMeter: View {
    let levelDb: Double
    let thresholdDb: Double

    var body: some View {
        HStack(spacing: 10) {
            Text("LEVEL").font(Theme.font(10, .bold)).tracking(1).foregroundStyle(Theme.dim)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Theme.cell)
                    Rectangle().fill(levelDb >= thresholdDb ? Theme.connected : Theme.dim)
                        .frame(width: geo.size.width * fraction(levelDb))
                    Rectangle().fill(Theme.warning).frame(width: 2).offset(x: geo.size.width * fraction(thresholdDb) - 1)
                }
            }
            .frame(height: 14)
            Text(levelDb <= AppConstants.SoundCheck.meterFloorDb ? "—" : String(format: "%.0f dB", levelDb))
                .font(Theme.font(12, .bold)).monospacedDigit().frame(width: 56, alignment: .trailing)
        }
    }

    private func fraction(_ db: Double) -> CGFloat {
        let floor = AppConstants.SoundCheck.meterFloorDb
        return CGFloat(clamp((db - floor) / -floor, 0, 1))
    }
}

/// One quadrant: its last strike's verdict, the latency, and the tally.
private struct SoundTile: View {
    @ObservedObject var model: AppModel
    @ObservedObject var sound: SoundDetector
    let q: Int

    private var stats: QuadrantSoundStats { sound.check.quadrants[q] }

    var body: some View {
        let color = Theme.quadrant(q), verdict = SoundTile.verdict(stats.last?.outcome, listening: sound.listening)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(MappingConstants.quadrantLetters[q]).font(Theme.font(28, .black)).foregroundStyle(color)
                Text(PadCircle.targetName(model, q).0).font(Theme.font(14, .bold)).foregroundStyle(Theme.dim).lineLimit(1)
                Spacer()
            }
            Spacer(minLength: 0)
            Text(verdict.text).font(Theme.font(34, .black)).foregroundStyle(verdict.color).lineLimit(1).minimumScaleFactor(0.4)
            Text(detail).font(Theme.font(15, .bold)).monospacedDigit().foregroundStyle(Theme.text.opacity(0.85))
            Spacer(minLength: 0)
            Text(tally).font(Theme.font(12)).monospacedDigit().foregroundStyle(Theme.dim)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Theme.cell)
        .overlay(Rectangle().stroke(color.opacity(0.6), lineWidth: 1))
    }

    private var detail: String {
        guard case .heard(let latency, let peak)? = stats.last?.outcome else { return " " }
        return String(format: "%.1f ms  ·  %.0f dB", latency, peak)
    }

    private var tally: String {
        let mean = stats.meanLatencyMs.map { String(format: "  ·  avg %.1f ms", $0) } ?? ""
        return "\(stats.heard) heard  ·  \(stats.silent) silent" + mean
    }

    /// The big word for an outcome.
    static func verdict(_ outcome: SoundOutcome?, listening: Bool) -> (text: String, color: Color) {
        switch outcome {
        case .heard?: return ("SOUND", Theme.connected)
        case .silent?: return ("NO SOUND", Theme.warning)
        case .waiting?: return ("…", Theme.text)
        case nil: return (listening ? "STRIKE IT" : "NOT LISTENING", Theme.faint)
        }
    }
}

/// The latest strikes, newest first, and sounds nobody struck.
private struct SoundLog: View {
    @ObservedObject var sound: SoundDetector

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("LAST STRIKES").font(Theme.font(10, .bold)).tracking(1).foregroundStyle(Theme.dim)
            ForEach(Array(sound.check.log.enumerated()), id: \.offset) { _, s in
                HStack(spacing: 8) {
                    Text(MappingConstants.quadrantLetters[s.quadrant]).font(Theme.font(13, .black))
                        .foregroundStyle(Theme.quadrant(s.quadrant)).frame(width: 16)
                    Text(SoundTile.verdict(s.outcome, listening: true).text).font(Theme.font(12, .bold))
                        .foregroundStyle(SoundTile.verdict(s.outcome, listening: true).color).frame(width: 80, alignment: .leading)
                    Text(line(s.outcome)).font(Theme.mono(11)).foregroundStyle(Theme.text.opacity(0.85))
                }
            }
            Spacer(minLength: 0)
            Text("Sounds with no strike: \(sound.check.strays)").font(Theme.font(12)).foregroundStyle(Theme.dim)
                .help("Sound on the input no strike asked for (another source, or the instrument's own sequencer)")
            Text("One input cannot tell sources apart: a sound answers every strike just before it.")
                .font(Theme.font(11)).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.rowAlt)
    }

    private func line(_ outcome: SoundOutcome) -> String {
        guard case .heard(let latency, let peak) = outcome else { return "" }
        return String(format: "%6.1f ms %5.0f dB", latency, peak)
    }
}
