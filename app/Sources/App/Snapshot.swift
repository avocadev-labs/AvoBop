import AppKit
import SwiftUI

/// `AVO BOP --snapshot <file.png>`: renders the main window with demo values (no MIDI opened) so the look can be
/// checked without the hardware. AppKit draws the view offscreen, so menus and text fields render as in the app.
enum Snapshot {
    /// - Parameters:
    ///   - path: where to write the PNG
    ///   - catalog: parameter databases
    /// - Returns: the exit status
    @MainActor
    static func run(path: String, catalog: ParamCatalog) -> Int32 {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let model = AppModel(catalog: catalog, io: nil)
        model.preset = PresetStore.firstLaunchPreset(catalog)
        model.showDemo(status: MidiStatus(padIn: true, padOut: true, output: nil, destinations: []),
                       live: demoLive(), message: "Read the BopPad (firmware 3.0.3): A note 3 ch14 · B note 1 ch14 · C note 0 ch14 · D note 4 ch14")
        let size = NSSize(width: AppConstants.Window.width, height: AppConstants.Window.height)
        let host = NSHostingView(rootView: MainView(model: model).frame(width: size.width, height: size.height))
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return 1 }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return 1 }
        do { try png.write(to: URL(fileURLWithPath: path)) } catch {
            FileHandle.standardError.write(Data("snapshot: \(error.localizedDescription)\n".utf8))
            return 1
        }
        print("wrote \(path)")
        return 0
    }

    /// A moment of playing: A held with pressure and radius, B just hit, A's pressure row and B's trig flashing.
    private static func demoLive() -> LiveSnapshot {
        var live = LiveSnapshot()
        live.time = 100
        live.sources[0].velocity = 0.82; live.sources[0].pressure = 0.63; live.sources[0].radius = 0.41
        live.held[0] = true
        live.hitAt[0] = 99.5
        live.sources[1].velocity = 0.55
        live.hitAt[1] = 99.95
        live.flashes[RowID(quadrant: 0, slot: 0)] = RowFlash(at: 99.98, value: 80, delivered: false)
        live.flashes[RowID(quadrant: 0, slot: 1)] = RowFlash(at: 99.2, value: 52, delivered: false)
        live.flashes[RowID(quadrant: 0, slot: nil)] = RowFlash(at: 99.5, value: 104, delivered: false)
        live.flashes[RowID(quadrant: 0, slot: 2)] = RowFlash(at: 99.5, value: 104, delivered: false)
        live.flashes[RowID(quadrant: 1, slot: nil)] = RowFlash(at: 99.95, value: 70, delivered: false)
        live.flashes[RowID(quadrant: 1, slot: 2)] = RowFlash(at: 99.95, value: 70, delivered: false)
        return live
    }
}
