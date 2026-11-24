import SwiftUI

/// A segmented level meter (▮▮▮▯▯): lit segments in the quadrant's colour, the last one partly lit.
struct MeterView: View {
    let value: Double
    let color: Color
    var segments = 8

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<segments, id: \.self) { i in
                let level = clamp(value * Double(segments) - Double(i), 0, 1)
                Rectangle()
                    .fill(Theme.cell)
                    .overlay(Rectangle().fill(color).opacity(level))
                    .frame(width: 7, height: 14)
            }
        }
        .accessibilityLabel("level \(Int(value * 100)) percent")
    }
}

/// A continuous bar (pressure, radius) with an optional threshold mark.
struct PressureBar: View {
    let value: Double
    let color: Color
    /// 0–1 where the roll starts; nil = no mark.
    var threshold: Double?
    var height: CGFloat = 12
    /// Colour of the threshold mark.
    var mark = Theme.text

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.window)
                Rectangle().fill(color).frame(width: geo.size.width * clamp(value, 0, 1))
                if let threshold {
                    Rectangle().fill(mark).frame(width: 3).offset(x: geo.size.width * threshold - 1.5)
                }
            }
        }
        .frame(height: height)
        .accessibilityLabel("level \(Int(value * 100)) percent")
    }
}

/// A connection indicator: "BopPad ●" when present, "Rytm ○ not connected" when not.
struct StatusDot: View {
    let label: String
    let connected: Bool
    var detail: String?

    var body: some View {
        HStack(spacing: 6) {
            Text(label).font(Theme.font(12, .bold)).foregroundStyle(Theme.text)
            Circle()
                .fill(connected ? Theme.connected : .clear)
                .overlay(Circle().stroke(connected ? Theme.connected : Theme.dim, lineWidth: 1.5))
                .frame(width: 9, height: 9)
            if let detail { Text(detail).font(Theme.font(11)).foregroundStyle(Theme.dim).lineLimit(1) }
        }
    }
}
