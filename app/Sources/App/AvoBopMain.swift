import AppKit
import SwiftUI

/// Entry: `--probe` (headless pad check), `--snapshot <png> [playing|trigger] [<built-in id>]` (render the window),
/// `--native <command>` (Native Expression Profile, NativeTool), `--sound-probe` (record an input, SoundProbe), `--selftest <folder>` (strikes and tab switches, headless), else the app.
@main
enum AvoBopMain {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--probe") { exit(Probe.run()) }
        if let i = args.firstIndex(of: "--native") { exit(NativeTool.run(Array(args[(i + 1)...]))) }
        if let i = args.firstIndex(of: "--sound-probe") { exit(SoundProbe.run(Array(args[(i + 1)...]))) }
        guard let resources = Bundle.main.resourceURL, let catalog = try? ParamCatalog.load(from: resources) else {
            FileHandle.standardError.write(Data("AVO BOP: parameter databases missing from the app bundle\n".utf8))
            exit(1)
        }
        if let i = args.firstIndex(of: "--snapshot") {
            let path = i + 1 < args.count ? args[i + 1] : "screenshot.png"
            let tab = i + 2 < args.count ? args[i + 2] : "playing"
            let preset = i + 3 < args.count ? args[i + 3] : BuiltInPresets.rytmIds[0]
            exit(MainActor.assumeIsolated { Snapshot.run(path: path, tab: tab, presetId: preset, catalog: catalog) })
        }
        if let i = args.firstIndex(of: "--selftest") {
            let folder = i + 1 < args.count ? args[i + 1] : FileManager.default.currentDirectoryPath
            exit(MainActor.assumeIsolated { SelfTest.run(folder: folder, catalog: catalog) })
        }
        claimMenuBarInstance("com.avocado.avobop")
        AvoBopApp.catalog = catalog
        AvoBopApp.main()
    }
}

/// The window app. The catalog is loaded by AvoBopMain before SwiftUI starts.
struct AvoBopApp: App {
    @NSApplicationDelegateAdaptor(BopDelegate.self) private var delegate
    nonisolated(unsafe) static var catalog: ParamCatalog?
    @StateObject private var model: AppModel

    init() {
        let io = MidiIO(rule: .automatic(.rytm))   // the model sets the active preset's rule at once
        let link = DeviceLink { io.sendToPad($0) }   // nil while the AVO BOP Link helper runs
        _model = StateObject(wrappedValue: AppModel(catalog: AvoBopApp.catalog ?? .empty, io: io, link: link))
    }

    var body: some Scene {
        Window("AVO BOP", id: "main") {
            MainView(model: model)
                .frame(minWidth: AppConstants.Window.width, minHeight: 360)
        }
        .commands { BopCommands() }
        .defaultSize(width: AppConstants.Window.width, height: AppConstants.Window.height)
    }
}

@MainActor private final class BopDelegate: NSObject, NSApplicationDelegate {
    static var openEditor: (() -> Void)?
    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "circle.grid.2x2.fill", accessibilityDescription: "AVO BOP")
        MenuBarActions.shared.attach(item, open: { Self.openEditor?() })
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

private struct BopCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        let _ = BopDelegate.openEditor = { openWindow(id: "main") }
        CommandGroup(after: .windowList) { Button("Open AVO BOP") { openWindow(id: "main") } }
    }
}
