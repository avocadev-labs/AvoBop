import SwiftUI

/// EXPRESSION (D19): the Expression Lab. Left: the Native profile and the four quadrants (rate, live gestures).
/// Centre: raw (grey) vs processed (quadrant colour) graphs of the chosen quadrant, its strikes and the measurements.
/// Right: that quadrant's calibration and gesture thresholds, the recent gestures and the raw MIDI log.
struct ExpressionTab: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                NativeProfileBox(model: model)
                ForEach(0..<4, id: \.self) { q in QuadrantCard(model: model, q: q) }
                Spacer(minLength: 0)
            }
            .frame(width: 250)
            .padding(12)
            Rectangle().fill(Theme.border).frame(width: 1)
            LabGraphs(model: model).padding(12)
            Rectangle().fill(Theme.border).frame(width: 1)
            ScrollView { CalibrationPanel(model: model).padding(12) }.frame(width: 330)
        }
    }
}

// MARK: left column

private struct NativeProfileBox: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("NATIVE PROFILE").font(Theme.font(11, .bold)).tracking(1.5)
                Spacer()
                Text(model.nativeProfileLoaded ? "ON PAD" : (model.pad.editBuffer == nil ? "NOT READ" : "OFF"))
                    .font(Theme.font(10, .bold)).foregroundStyle(model.nativeProfileLoaded ? Theme.connected : Theme.warning)
            }
            HStack(spacing: 6) {
                Button("LOAD") { model.loadNativeProfile() }.buttonStyle(FlatButtonStyle(fill: Theme.send, stroke: Theme.send))
                    .help("Back up the pad, then load the Native Expression Profile into its edit buffer (no slot is stored)")
                Button("RESTORE") { model.restorePadEditBuffer() }.buttonStyle(FlatButtonStyle())
                    .help("Put the backed-up edit buffer back")
                Button("READ") { model.readPad() }.buttonStyle(FlatButtonStyle())
            }
            Text(model.message).font(Theme.font(10)).foregroundStyle(Theme.dim).lineLimit(3)
        }
        .padding(10)
        .background(Theme.row)
    }
}

private struct QuadrantCard: View {
    @ObservedObject var model: AppModel
    let q: Int

    var body: some View {
        let lab = model.lab.quadrants[q], chosen = model.labQuadrant == q
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(MappingConstants.quadrantLetters[q]).font(Theme.font(20, .black)).foregroundStyle(Theme.quadrant(q))
                Text(lab.gestures.held ? "TOUCHED" : "—").font(Theme.font(10, .bold)).foregroundStyle(Theme.dim)
                Spacer()
                Text(lab.rateHz > 0 ? String(format: "%.0f Hz", lab.rateHz) : "").font(Theme.mono(11)).foregroundStyle(Theme.dim)
            }
            GestureLights(state: lab.gestures, events: model.lab.events.filter { $0.quadrant == q }, time: model.lab.time,
                          color: Theme.quadrant(q))
        }
        .padding(10)
        .background(chosen ? Theme.cell : Theme.row)
        .overlay(Rectangle().stroke(chosen ? Theme.quadrant(q) : .clear, lineWidth: 2))
        .contentShape(Rectangle())
        .onTapGesture { model.labQuadrant = q }
    }
}

/// Eight chips: lit while a gesture is active, flashing after a momentary one (strike, release, choke).
private struct GestureLights: View {
    let state: GestureState
    let events: [GestureEvent]
    let time: Double
    let color: Color
    private static let flashSeconds = 0.4

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 4), spacing: 3) {
            ForEach(GestureKind.allCases, id: \.self) { kind in
                let level = self.level(kind)
                Text(kind.rawValue.uppercased()).font(Theme.font(9, .bold)).tracking(0.5)
                    .frame(maxWidth: .infinity).frame(height: 18)
                    .foregroundStyle(level > 0.3 ? Theme.window : Theme.dim)
                    .background(level > 0 ? color.opacity(0.25 + 0.75 * level) : Theme.window)
            }
        }
    }

    private func level(_ kind: GestureKind) -> Double {
        if state.active.contains(kind) { return 1 }
        guard let last = events.last(where: { $0.kind == kind }) else { return 0 }
        return clamp(1 - (time - last.at) / GestureLights.flashSeconds, 0, 1)
    }
}

// MARK: centre

private struct LabGraphs: View {
    @ObservedObject var model: AppModel
    static let windowSeconds = 3.0

    var body: some View {
        let q = model.labQuadrant, lab = model.lab.quadrants[q]
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("QUADRANT \(MappingConstants.quadrantLetters[q])").font(Theme.font(13, .black)).tracking(2)
                    .foregroundStyle(Theme.quadrant(q))
                Text("grey = raw from the pad · colour = processed").font(Theme.font(10)).foregroundStyle(Theme.dim)
                Spacer()
                Button("RESET RANGE") { model.resetLabRanges() }.buttonStyle(FlatButtonStyle())
            }
            ForEach(ExpressionLab.graphed, id: \.self) { stream in
                StreamGraph(stream: stream, samples: lab.history[stream] ?? [], range: lab.ranges[stream],
                            now: model.lab.time, window: LabGraphs.windowSeconds, color: Theme.quadrant(q))
            }
            VelocityBars(velocities: lab.velocities, color: Theme.quadrant(q))
            LabStats(lab: model.lab, quadrant: lab)
        }
    }
}

private struct StreamGraph: View {
    let stream: LabStream
    let samples: [LabSample]
    let range: LabRange?
    let now: Double
    let window: Double
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(stream.title).font(Theme.font(10, .bold)).tracking(1).foregroundStyle(Theme.dim)
                Spacer()
                Text(rangeText).font(Theme.mono(10)).foregroundStyle(Theme.dim)
                Text(String(format: "%.3f", samples.last?.value ?? 0)).font(Theme.mono(11)).foregroundStyle(color)
            }
            Canvas { ctx, size in
                if stream.isBipolar {
                    ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: size.height / 2)); $0.addLine(to: CGPoint(x: size.width, y: size.height / 2)) },
                               with: .color(Theme.faint), lineWidth: 1)
                }
                ctx.stroke(path(size, \.raw), with: .color(Theme.dim.opacity(0.7)), lineWidth: 1)
                ctx.stroke(path(size, \.value), with: .color(color), lineWidth: 2)
            }
            .frame(maxWidth: .infinity, minHeight: 92)
            .background(Theme.row)
        }
    }

    private var rangeText: String {
        guard let r = range, r.min <= r.max else { return "" }
        let scale = 127.0
        return String(format: "min %.0f  max %.0f", r.min * scale, r.max * scale)
    }

    /// One line through the samples of the last `window` seconds; a gap over 50 ms (between touches) breaks it.
    private func path(_ size: CGSize, _ key: KeyPath<LabSample, Double>) -> Path {
        var p = Path()
        let start = now - window
        var last = -Double.infinity
        for s in samples where s.t >= start {
            let v = s[keyPath: key]
            let y = stream.isBipolar ? (1 - (clamp(v, -1, 1) + 1) / 2) : (1 - clamp(v, 0, 1))
            let pt = CGPoint(x: (s.t - start) / window * size.width, y: y * size.height)
            if s.t - last > 0.05 { p.move(to: pt) } else { p.addLine(to: pt) }
            last = s.t
        }
        return p
    }
}

private struct VelocityBars: View {
    let velocities: [Double]
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("STRIKE VELOCITY (last 16)").font(Theme.font(10, .bold)).tracking(1).foregroundStyle(Theme.dim)
                Spacer()
                Text(velocities.last.map { "\(Int(($0 * 127).rounded()))" } ?? "").font(Theme.mono(11)).foregroundStyle(color)
            }
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(velocities.enumerated()), id: \.offset) { _, v in
                    Rectangle().fill(color).frame(height: max(2, 50 * v))
                }
                Spacer(minLength: 0)
            }
            .frame(height: 52, alignment: .bottom)
            .padding(.horizontal, 4)
            .background(Theme.row)
        }
    }
}

private struct LabStats: View {
    let lab: LabSnapshot
    let quadrant: LabQuadrant

    var body: some View {
        let jitter = quadrant.jitter()
        HStack(spacing: 18) {
            stat("UPDATE RATE", quadrant.rateHz > 0 ? String(format: "%.0f Hz", quadrant.rateHz) : "—")
            stat("FRAMES", "\(quadrant.frames)")
            stat("PRESSURE NOISE (raw − processed)", String(format: "p-p %.0f · σ %.2f", jitter.pp, jitter.std))
            stat("MIDI → ENGINE", String(format: "%.2f ms (max %.1f)", lab.transportMs, lab.transportMaxMs))
            stat("PROCESSING", String(format: "%.0f µs", lab.processUs))
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Theme.font(9, .bold)).tracking(1).foregroundStyle(Theme.dim)
            Text(value).font(Theme.mono(12))
        }
    }
}
