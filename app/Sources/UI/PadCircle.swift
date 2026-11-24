import SwiftUI

/// The BopPad as it lies on the table (BopPad Editor, checked 2026-11-05): D top-left, A top-right, C bottom-left,
/// B bottom-right, each in its editor colour. A wedge shows its letter and what it plays, lights with live input and
/// selects its quadrant for TRIGGER when clicked.
struct PadCircle: View {
    @ObservedObject var model: AppModel
    var size: CGFloat = 250

    /// Start angle of each quadrant's wedge (degrees, clockwise from 3 o'clock): A, B, C, D.
    static let startAngles: [Double] = [-90, 0, 90, 180]
    private static let hole: CGFloat = 0.22

    var body: some View {
        ZStack {
            Circle().fill(Theme.window).frame(width: size * Self.hole)   // the wedges' hole; under them, so labels may overlap it
            ForEach(0..<4, id: \.self) { q in wedge(q) }
            Text("BOP").font(Theme.font(11, .black)).tracking(2).foregroundStyle(Theme.dim)
        }
        .frame(width: size, height: size)
    }

    private func wedge(_ q: Int) -> some View {
        let shape = Wedge(start: Self.startAngles[q], hole: Self.hole)
        let available = model.target.action(model.preset.quadrants[q].action)?.isAvailable ?? true
        let color = available ? Theme.quadrant(q) : Theme.faint
        let chosen = model.selected == q
        return ZStack {
            shape.fill(Theme.cell)
            shape.fill(color).opacity(0.3 + 0.7 * QuadrantActivity.level(model.live, q))
            shape.stroke(chosen ? Theme.text : Theme.window, lineWidth: chosen ? 3 : 4)
            label(q, available: available).position(Self.labelPoint(q, size))
        }
        .contentShape(shape)
        .onTapGesture { model.select(q) }
        .help("Quadrant \(MappingConstants.quadrantLetters[q]): click to edit how it responds")
    }

    private func label(_ q: Int, available: Bool) -> some View {
        VStack(spacing: 1) {
            Text(MappingConstants.quadrantLetters[q]).font(Theme.font(24, .black))
            let name = PadCircle.targetName(model, q)
            Text(name.0).font(Theme.font(13, .bold)).lineLimit(1).minimumScaleFactor(0.6)
            if !name.1.isEmpty { Text(name.1).font(Theme.font(10)).foregroundStyle(Theme.text.opacity(0.75)) }
            if !available {
                Text("UNAVAILABLE").font(Theme.font(8, .bold)).lineLimit(1).fixedSize().foregroundStyle(Theme.warning)
            }
        }
        .frame(width: size * 0.3)
        .foregroundStyle(Theme.text)
    }

    /// What a quadrant plays, as the wedge names it: ("BD", ""), ("Accent", "STEP 8"), ("Run", "").
    static func targetName(_ model: AppModel, _ q: Int) -> (String, String) {
        let quad = model.preset.quadrants[q], info = model.target
        let instrument = info.instruments[quad.instrument]
        guard model.preset.target == .dthing, let action = info.action(quad.action) else {
            return quad.label.isEmpty ? (instrument, "") : (quad.label, instrument)
        }
        return (quad.label.isEmpty ? action.name : quad.label, action.kind == .step ? instrument : "")
    }

    private static func labelPoint(_ q: Int, _ size: CGFloat) -> CGPoint {
        let mid = (startAngles[q] + 45) * .pi / 180, r = size / 2 * 0.64
        return CGPoint(x: size / 2 + r * cos(mid), y: size / 2 + r * sin(mid))
    }
}

/// How lit a quadrant is drawn, shared by both tabs so they always agree.
enum QuadrantActivity {
    /// 0–1: its strike flash, or its pressure while held.
    static func level(_ live: LiveSnapshot, _ q: Int) -> Double {
        max(live.strikeFlash(q), live.meter(q, .velocity) * 0.6, live.held[q] ? max(0.45, live.meter(q, .pressure)) : 0)
    }
}

/// A quarter of a ring: from `start` degrees clockwise over 90°, between `hole` and 1 of the radius.
struct Wedge: Shape {
    let start: Double
    let hole: CGFloat

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY), r = min(rect.width, rect.height) / 2
        var p = Path()
        p.addArc(center: c, radius: r, startAngle: .degrees(start), endAngle: .degrees(start + 90), clockwise: false)
        p.addArc(center: c, radius: r * hole, startAngle: .degrees(start + 90), endAngle: .degrees(start), clockwise: true)
        p.closeSubpath()
        return p
    }
}
