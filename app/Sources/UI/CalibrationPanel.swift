import SwiftUI

/// The EXPRESSION tab's right column: calibration of one stream and the gesture thresholds of the shown quadrant,
/// then the recent gestures and the raw MIDI log. Every change reaches the engine at once (AppModel.expression).
struct CalibrationPanel: View {
    @ObservedObject var model: AppModel
    @State private var stream = ModSource.pressure

    var body: some View {
        let q = model.labQuadrant
        VStack(alignment: .leading, spacing: 10) {
            header("CALIBRATION \(MappingConstants.quadrantLetters[q])", color: Theme.quadrant(q))
            Picker("", selection: $stream) {
                ForEach(ExpressionInput.streams, id: \.self) { Text(LabText.name($0)).tag($0) }
            }
            .labelsHidden()
            slider("FLOOR", calibration(\.floor), 0...0.9, "%.2f")
            slider("CEILING", calibration(\.ceiling), 0.1...1, "%.2f")
            slider("DEAD ZONE", calibration(\.deadZone), 0...0.5, "%.2f")
            slider("CURVE", calibration(\.curve), 0.3...3, "%.2f")
            slider("SMOOTH AT REST (Hz)", smoothing(\.minCutoff), 0...20, "%.1f")
            slider("SMOOTH SPEED (β)", smoothing(\.beta), 0...30, "%.1f")
            HStack(spacing: 6) {
                Button("LEARN RANGE") { learnRange(q) }.buttonStyle(FlatButtonStyle())
                    .help("Floor and ceiling from the range played since RESET RANGE")
                Button("DEFAULT") { model.expression[q].calibration[stream] = nil }.buttonStyle(FlatButtonStyle())
            }
            header("GESTURES \(MappingConstants.quadrantLetters[q])", color: Theme.quadrant(q))
            slider("PRESS LEVEL", gesture(\.pressLevel), 0.02...0.8, "%.2f")
            slider("PRESS AFTER (s)", gesture(\.pressHoldSeconds), 0.03...0.5, "%.2f")
            slider("SLIDE DISTANCE", gesture(\.slideDistance), 0.02...0.4, "%.2f")
            slider("SCRUB SPEED (/s)", gesture(\.scrubSpeed), 0.2...5, "%.1f")
            slider("ROLL GAP (s)", gesture(\.rollGapSeconds), 0.05...0.3, "%.2f")
            slider("CHOKE: SOFT LANDING <", gesture(\.chokeVelocity), 0.05...0.6, "%.2f")
            slider("CHOKE: SQUEEZE >", gesture(\.chokePressure), 0.1...1, "%.2f")
            slider("RELEASE FLICK RATE (/s)", gesture(\.flickRate), 0.5...15, "%.1f")
            Button("COPY TO ALL QUADRANTS") { model.expression = Array(repeating: model.expression[q], count: 4) }
                .buttonStyle(FlatButtonStyle())
            header("RECENT GESTURES", color: Theme.text)
            EventList(events: model.lab.events, now: model.lab.time)
            header("RAW MIDI", color: Theme.text)
            RawLog(log: model.lab.log)
        }
    }

    // MARK: bindings into model.expression[labQuadrant]

    private func calibration(_ key: WritableKeyPath<Calibration, Double>) -> Binding<Double> {
        let q = model.labQuadrant, s = stream
        return Binding(get: { model.expression[q].calibration(s)[keyPath: key] },
                       set: { v in
                           var c = model.expression[q].calibration(s)
                           c[keyPath: key] = v
                           model.expression[q].calibration[s] = c
                       })
    }

    private func smoothing(_ key: WritableKeyPath<Smoothing, Double>) -> Binding<Double> {
        calibration((\Calibration.smoothing).appending(path: key))
    }

    private func gesture(_ key: WritableKeyPath<GestureSettings, Double>) -> Binding<Double> {
        let q = model.labQuadrant
        return Binding(get: { model.expression[q].gestures[keyPath: key] },
                       set: { model.expression[q].gestures[keyPath: key] = $0 })
    }

    private func learnRange(_ q: Int) {
        let lab = model.lab.quadrants[q]
        let range: (Double, Double)?
        switch stream {
        case .velocity: range = lab.velocities.min().flatMap { lo in lab.velocities.max().map { (lo, $0) } }
        default: range = LabText.labStream(stream).flatMap { lab.ranges[$0] }.flatMap { $0.min < $0.max ? ($0.min, $0.max) : nil }
        }
        guard let (lo, hi) = range else { return }
        var c = model.expression[q].calibration(stream)
        c.floor = lo
        c.ceiling = max(hi, lo + 0.05)
        model.expression[q].calibration[stream] = c
    }

    // MARK: rows

    private func header(_ text: String, color: Color) -> some View {
        Text(text).font(Theme.font(11, .black)).tracking(1.5).foregroundStyle(color).padding(.top, 4)
    }

    private func slider(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ format: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(label).font(Theme.font(9, .bold)).tracking(1).foregroundStyle(Theme.dim)
                Spacer()
                Text(String(format: format, value.wrappedValue)).font(Theme.mono(10))
            }
            Slider(value: value, in: range).controlSize(.mini)
        }
    }
}

enum LabText {
    static func name(_ s: ModSource) -> String {
        switch s {
        case .velocity: return "Velocity"
        case .pressure: return "Pressure"
        case .radius: return "Radius"
        case .initialRadius: return "Initial radius"
        case .relativeRadius: return "Relative radius"
        case .off: return "Off"
        }
    }

    static func labStream(_ s: ModSource) -> LabStream? {
        switch s {
        case .pressure: return .pressure
        case .radius, .initialRadius: return .radius
        case .relativeRadius: return .relativeRadius
        default: return nil
        }
    }
}

private struct EventList: View {
    let events: [GestureEvent]
    let now: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(events.suffix(8).reversed().enumerated()), id: \.offset) { _, e in
                HStack(spacing: 6) {
                    Text(MappingConstants.quadrantLetters[max(0, e.quadrant)]).font(Theme.font(11, .black))
                        .foregroundStyle(Theme.quadrant(max(0, e.quadrant)))
                    Text(e.kind.rawValue.uppercased()).font(Theme.font(10, .bold))
                    Text(String(format: "%.2f", e.strength)).font(Theme.mono(10))
                    Spacer()
                    Text(String(format: "%.1f s ago", now - e.at)).font(Theme.mono(9)).foregroundStyle(Theme.dim)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading)
    }
}

private struct RawLog: View {
    let log: [LabMessage]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(log.reversed().enumerated()), id: \.offset) { _, m in
                Text(RawLog.describe(m.bytes)).font(Theme.mono(10)).foregroundStyle(Theme.dim)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading)
    }

    /// "ch1 CC20 35" / "ch2 ON 60 v88" / "ch1 PB 4480".
    static func describe(_ b: [UInt8]) -> String {
        guard let s = b.first else { return "" }
        let ch = "ch\(Int(s & 0x0F) + 1)", hex = b.map { String(format: "%02X", $0) }.joined(separator: " ")
        let text: String
        switch s & 0xF0 {
        case 0x90 where b.count > 2 && b[2] > 0: text = "ON \(b[1]) v\(b[2])"
        case 0x80, 0x90: text = "OFF \(b[1])"
        case 0xB0 where b.count > 2: text = "CC\(b[1]) \(b[2])"
        case 0xE0 where b.count > 2: text = "PB \(Int(b[1]) | Int(b[2]) << 7)"
        default: text = ""
        }
        return "\(hex)  \(ch) \(text)"
    }
}
