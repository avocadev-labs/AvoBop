import SwiftUI

/// The BopPad Editor's look (D12): flat greys, white Lato text, one colour per quadrant.
enum Theme {
    static let window = Color(hex: 0x2D2D2D)
    static let panel = Color(hex: 0x646464)
    static let border = Color(hex: 0x595959)
    static let cell = Color(hex: 0x4A4A4A)
    static let row = Color(hex: 0x353535)
    static let rowAlt = Color(hex: 0x323232)
    static let text = Color.white
    static let dim = Color(hex: 0x9A9A9A)
    static let faint = Color(hex: 0x6A6A6A)
    static let warning = Color(hex: 0xFED232)
    static let send = Color(hex: 0x4682B4)
    static let connected = Color(hex: 0x5BD15B)

    /// Quadrant A #00adef, B #9a6aad, C #ec008c, D #f1592a.
    static let quadrants = [Color(hex: 0x00ADEF), Color(hex: 0x9A6AAD), Color(hex: 0xEC008C), Color(hex: 0xF1592A)]

    static func quadrant(_ q: Int) -> Color { quadrants[q % quadrants.count] }

    /// Lato (the editor's font) at a weight; SwiftUI falls back to the system font when it is not installed.
    static func font(_ size: CGFloat, _ weight: LatoWeight = .regular) -> Font { .custom(weight.rawValue, size: size) }

    static func mono(_ size: CGFloat) -> Font { .system(size: size, design: .monospaced) }

    enum LatoWeight: String {
        case light = "Lato-Light", regular = "Lato-Regular", bold = "Lato-Bold", black = "Lato-Black"
    }
}

extension Color {
    /// A colour from 0xRRGGBB.
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// A flat editor-style button: thin light border, filled when prominent.
struct FlatButtonStyle: ButtonStyle {
    var fill: Color = .clear
    var stroke: Color = Theme.dim

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.font(12, .bold))
            .tracking(1)
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(configuration.isPressed ? Theme.panel : fill)
            .overlay(Rectangle().stroke(stroke, lineWidth: 1))
            .contentShape(Rectangle())
    }
}
