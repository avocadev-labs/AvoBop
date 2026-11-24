import AppKit
import SwiftUI

/// The main window drawn offscreen: the real MainView on a borderless window, so menus and text fields render as in
/// the app and SwiftUI keeps updating it while the model changes.
@MainActor
final class OffscreenWindow {
    private let host: NSHostingView<AnyView>
    private let window: NSWindow

    init(model: AppModel) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let size = NSSize(width: AppConstants.Window.width, height: AppConstants.Window.height)
        host = NSHostingView(rootView: AnyView(MainView(model: model).frame(width: size.width, height: size.height)))
        host.frame = NSRect(origin: .zero, size: size)
        window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
    }

    /// Lets SwiftUI and the timers run for a moment.
    func settle(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    /// Lays the view out and writes it as a PNG.
    /// - Returns: false when it could not be drawn or written
    func write(_ path: String) -> Bool {
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        do { try png.write(to: URL(fileURLWithPath: path)) } catch {
            FileHandle.standardError.write(Data("snapshot: \(error.localizedDescription)\n".utf8))
            return false
        }
        return true
    }
}

/// `AVO BOP --snapshot <file.png> [playing|trigger] [<built-in id>]`: renders the main window with demo values (no
/// MIDI opened) so the look can be checked without the hardware.
enum Snapshot {
    /// - Parameters:
    ///   - path: where to write the PNG
    ///   - tab: "playing" or "trigger"
    ///   - presetId: a built-in kit ("ar1" … "dt3")
    ///   - catalog: parameter databases
    /// - Returns: the exit status
    @MainActor
    static func run(path: String, tab: String, presetId: String, catalog: ParamCatalog) -> Int32 {
        let model = AppModel(catalog: catalog, io: nil)
        let ids = BuiltInPresets.rytmIds + BuiltInPresets.dthingIds
        model.switchTo(ids.contains(presetId) ? presetId : BuiltInPresets.rytmIds[0])
        model.select(1)
        model.showDemo(status: MidiStatus(padIn: true, padOut: true, output: "Elektron Analog Rytm MKII", destinations: []),
                       live: demoLive(), message: "Pad slot 1 active (confirmed by read-back)",
                       tab: AppTab(rawValue: tab.uppercased()) ?? .playing, lab: demoLab())
        let window = OffscreenWindow(model: model)
        window.settle(0.3)
        guard window.write(path) else { return 1 }
        print("wrote \(path)")
        return 0
    }

    /// A moment of playing: A held lightly, B (the snare) rolling under pressure, C just struck.
    private static func demoLive() -> LiveSnapshot {
        var live = LiveSnapshot()
        live.time = 100
        live.sources[0].velocity = 0.82; live.sources[0].pressure = 0.3; live.sources[0].radius = 0.41
        live.held[0] = true
        live.hitAt[0] = 99.5; live.strikeAt[0] = 99.5; live.strikeVelocity[0] = 104; live.strikeCount[0] = 3
        live.sources[1].velocity = 0.7; live.sources[1].pressure = 0.72; live.sources[1].radius = 0.5
        live.held[1] = true; live.rolling[1] = true; live.rollRepeats[1] = 14
        live.hitAt[1] = 99.97; live.strikeAt[1] = 98.9; live.strikeVelocity[1] = 89; live.strikeCount[1] = 2
        live.sources[2].velocity = 0.5
        live.hitAt[2] = 99.95; live.strikeAt[2] = 99.95; live.strikeVelocity[2] = 64; live.strikeCount[2] = 1
        live.flashes[RowID(quadrant: 1, slot: 0)] = RowFlash(at: 99.98, value: 80, delivered: true)
        live.flashes[RowID(quadrant: 1, slot: nil)] = RowFlash(at: 99.97, value: 89, delivered: true)
        return live
    }

    /// The lab after three seconds of play on A: four strikes soft → hard, then a held swell that slides outwards
    /// (with ±1 LSB sensor noise), as the pad's 11 ms frames.
    private static func demoLab() -> LabSnapshot {
        var lab = ExpressionLab()
        var t = 97.0
        let send = { (lab: inout ExpressionLab, b: [UInt8], t: Double) in lab.receive(b, arrivedAt: t, now: t + 0.0004) }
        let frame = { (lab: inout ExpressionLab, p: Double, r: Double, t: Double) in
            send(&lab, [0xB0, 20, UInt8(clamp(Int(p * 127), 0, 127))], t)
            send(&lab, [0xB0, 21, UInt8(clamp(Int(r * 127), 0, 127))], t)
            send(&lab, [0xB0, 23, UInt8(clamp(Int(abs(r - 0.3) * 127), 0, 127))], t)
        }
        for (i, v) in [30, 60, 90, 120].enumerated() {
            send(&lab, [0xB0, 22, 40], t); send(&lab, [0x90, 60, UInt8(v)], t)
            for k in 0..<4 { t += 0.011; frame(&lab, [0.5, 0.3, 0.1, 0][k] * Double(i + 1) / 4, 0.32, t) }
            send(&lab, [0x80, 60, 0], t); t += 0.25
        }
        send(&lab, [0xB0, 22, 38], t); send(&lab, [0x90, 60, 70], t)
        for k in 0..<180 {
            t += 0.011
            let swell = 0.2 + 0.5 * sin(Double(k) / 180 * .pi), noise = Double([0, 1, -1, 0, 1][k % 5]) / 127
            frame(&lab, swell + noise, 0.3 + Double(max(0, k - 60)) * 0.003 + noise, t)
        }
        return lab.snapshot(at: t)
    }
}
