import SwiftUI

/// Column widths shared by the rows and the column header.
enum RowLayout {
    static let quadrant: CGFloat = 26
    static let element: CGFloat = 112
    static let meter: CGFloat = 76
    static let arrow: CGFloat = 30
    static let track: CGFloat = 44
    static let section: CGFloat = 48
    static let parameter: CGFloat = 150
    static let message: CGFloat = 92
    static let channel: CGFloat = 44
    static let value: CGFloat = 52
    static let height: CGFloat = 34
}

/// One mapping: quadrant letter, BopPad element and its live meter → Rytm track, section, parameter, message,
/// channel and the last value sent. Glows in the quadrant's colour when its message goes out (outlined only when no
/// output took it).
struct MappingRowView: View {
    let row: MappingRow
    let meter: Double
    let flash: Double
    let lastSent: RowFlash?
    let striped: Bool
    let onEdit: () -> Void
    let onRemove: () -> Void

    private var color: Color { Theme.quadrant(row.quadrant) }
    private var delivered: Bool { lastSent?.delivered ?? false }

    var body: some View {
        HStack(spacing: 0) {
            Text(MappingConstants.quadrantLetters[row.quadrant])
                .font(Theme.font(17, .black)).foregroundStyle(color)
                .frame(width: RowLayout.quadrant, alignment: .leading)
            Text(RowLabels.element(row.element))
                .font(Theme.font(13)).foregroundStyle(Theme.text)
                .frame(width: RowLayout.element, alignment: .leading)
            MeterView(value: meter, color: color)
                .frame(width: RowLayout.meter, alignment: .leading)
            Text("→")
                .font(Theme.font(16, .bold))
                .foregroundStyle(flash > 0 ? color : Theme.faint)
                .frame(width: RowLayout.arrow)
            Text(row.track)
                .font(Theme.font(14, .black)).foregroundStyle(Theme.text)
                .frame(width: RowLayout.track, alignment: .leading)
            Text(row.section)
                .font(Theme.font(10, .bold)).tracking(0.8)
                .foregroundStyle(row.isTrigger ? Theme.window : Theme.text)
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(row.isTrigger ? Theme.text : Theme.cell)
                .frame(width: RowLayout.section, alignment: .leading)
            Text(row.parameter)
                .font(Theme.font(13)).foregroundStyle(Theme.text).lineLimit(1)
                .frame(width: RowLayout.parameter, alignment: .leading)
            Text(row.message)
                .font(Theme.mono(12)).foregroundStyle(Theme.text)
                .frame(width: RowLayout.message, alignment: .leading)
            Text(RowLabels.channel(row.channel))
                .font(Theme.mono(12)).foregroundStyle(row.channel == 0 ? Theme.warning : Theme.text)
                .frame(width: RowLayout.channel, alignment: .leading)
            // in parentheses when no output took it (no Rytm connected)
            Text(lastSent.map { $0.delivered ? "\($0.value)" : "(\($0.value))" } ?? "–")
                .font(Theme.mono(12)).foregroundStyle(Theme.dim)
                .frame(width: RowLayout.value, alignment: .trailing)
                .help(delivered ? "Last value sent" : "Last value, not delivered: no output connected")
            Spacer(minLength: 8)
            rowButton("pencil", help: "Edit this mapping", action: onEdit)
            if row.isTrigger {
                Color.clear.frame(width: 26)
            } else {
                rowButton("xmark", help: "Remove this mapping", action: onRemove)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: RowLayout.height)
        .background(striped ? Theme.rowAlt : Theme.row)
        .background(alignment: .leading) { Rectangle().fill(color).frame(width: 3) }
        .overlay {
            Rectangle().fill(color.opacity(delivered ? 0.28 * flash : 0))
            Rectangle().stroke(color.opacity(flash), lineWidth: delivered ? 0 : 1.5)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: onEdit)
    }

    private func rowButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.dim)
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// The column titles above the rows: BOPPAD on the left, ANALOG RYTM MKII on the right.
struct ColumnHeader: View {
    let targetLabel: String

    var body: some View {
        HStack(spacing: 0) {
            Text("BOPPAD").frame(width: RowLayout.quadrant + RowLayout.element + RowLayout.meter, alignment: .leading)
            Text("→").frame(width: RowLayout.arrow)
            Text(targetLabel)
                .frame(width: RowLayout.track + RowLayout.section + RowLayout.parameter, alignment: .leading)
            Text("MESSAGE").frame(width: RowLayout.message, alignment: .leading)
            Text("CH").frame(width: RowLayout.channel, alignment: .leading)
            Text("SENT").frame(width: RowLayout.value, alignment: .trailing)
            Spacer()
        }
        .font(Theme.font(11, .bold)).tracking(1.5).foregroundStyle(Theme.dim)
        .padding(.horizontal, 12)
        .frame(height: 26)
    }
}
