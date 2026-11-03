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
