import SwiftUI

/// PLAYING: the four quadrants as large tiles, laid out like the pad on the table (D A / C B). A tile names its
/// sound, flashes on every strike, and shows held pressure on its own bar so a roll is visible. Clicking a tile
/// plays it like a strike (held while the mouse is down).
struct PlayingTab: View {
    @ObservedObject var model: AppModel

    /// Rows of the hardware layout: D top-left, A top-right, C bottom-left, B bottom-right.
    static let layout = [[3, 0], [2, 1]]

    var body: some View {
        VStack(spacing: Layout.gap) {
            ForEach(Self.layout, id: \.self) { row in
                HStack(spacing: Layout.gap) {
                    ForEach(row, id: \.self) { q in PlayTile(model: model, q: q) }
                }
            }
        }
        .padding(Layout.gap)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    enum Layout {
        static let gap: CGFloat = 12
    }
}

/// One quadrant in PLAYING.
struct PlayTile: View {
    @ObservedObject var model: AppModel
    let q: Int
    @State private var mouseDown = false

    private var live: LiveSnapshot { model.live }
    private var color: Color { Theme.quadrant(q) }

    var body: some View {
        let name = PadCircle.targetName(model, q)
        ZStack {
            Rectangle().fill(Theme.cell)
            Rectangle().fill(color).opacity(0.18 + 0.82 * live.strikeFlash(q))
            VStack(spacing: 0) {
                header
                Spacer(minLength: 4)
                Text(name.0).font(Theme.font(64, .black)).lineLimit(1).minimumScaleFactor(0.3)
                if !name.1.isEmpty { Text(name.1).font(Theme.font(16, .bold)).foregroundStyle(Theme.text.opacity(0.75)) }
                Spacer(minLength: 4)
                pressure
            }
            .padding(16)
        }
        .overlay(Rectangle().stroke(live.rolling[q] ? Theme.text : color.opacity(0.6), lineWidth: live.rolling[q] ? 3 : 1))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in
                guard !mouseDown else { return }
                mouseDown = true
                model.play(.press(velocity: AppConstants.Audition.velocity), on: q)
            }
            .onEnded { _ in
                mouseDown = false
                model.play(.release, on: q)
            })
        .help("Quadrant \(MappingConstants.quadrantLetters[q]): click to play")
        .accessibilityLabel("Quadrant \(MappingConstants.quadrantLetters[q]), \(name.0)")
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(MappingConstants.quadrantLetters[q]).font(Theme.font(28, .black)).foregroundStyle(color)
            Spacer()
            if live.strikeCount[q] > 0 {
                Text("VEL").font(Theme.font(10, .bold)).tracking(1).foregroundStyle(Theme.dim)
                Text("\(live.strikeVelocity[q])").font(Theme.font(22, .black))
                    .foregroundStyle(live.strikeIsFresh(q) ? Theme.text : Theme.dim)
                    .monospacedDigit()
            }
        }
    }

    private var pressure: some View {
        let roll = model.preset.quadrants[q].roll
        return HStack(spacing: 10) {
            Text(live.rolling[q] ? "ROLL" : live.held[q] ? "HELD" : "PRESS")
                .font(Theme.font(11, .black)).tracking(1.5)
                .foregroundStyle(live.rolling[q] ? Theme.window : live.held[q] ? Theme.text : Theme.dim)
                .frame(width: 52, height: 20)
                .background(live.rolling[q] ? Theme.text : .clear)
            // white on a dark track: readable however brightly the tile is flashing
            PressureBar(value: live.held[q] ? live.sources[q].pressure : 0, color: Theme.text,
                        threshold: roll.enabled ? roll.threshold : nil, height: 14, mark: color)
        }
    }
}
