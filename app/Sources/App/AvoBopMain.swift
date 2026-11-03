import AppKit
import SwiftUI

/// Entry: `--probe` (headless pad check), `--snapshot <png>` (render the window), else the app.
@main
enum AvoBopMain {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--probe") { exit(Probe.run()) }
        guard let resources = Bundle.main.resourceURL, let catalog = try? ParamCatalog.load(from: resources) else {
            FileHandle.standardError.write(Data("AVO BOP: parameter databases missing from the app bundle\n".utf8))
            exit(1)
        }
        if let i = args.firstIndex(of: "--snapshot") {
            let path = i + 1 < args.count ? args[i + 1] : "screenshot.png"
            exit(MainActor.assumeIsolated { Snapshot.run(path: path, catalog: catalog) })
        }
        AvoBopApp.catalog = catalog
        AvoBopApp.main()
    }
}

/// The window app. The catalog is loaded by AvoBopMain before SwiftUI starts.
struct AvoBopApp: App {
    nonisolated(unsafe) static var catalog: ParamCatalog?
    @StateObject private var model: AppModel

    init() {
        let io = MidiIO(chosenOutput: UserDefaults.standard.string(forKey: AppConstants.DefaultsKey.output))
        _model = StateObject(wrappedValue: AppModel(catalog: AvoBopApp.catalog ?? .empty, io: io))
    }

    var body: some Scene {
        Window("AVO BOP", id: "main") {
            MainView(model: model)
                .frame(minWidth: AppConstants.Window.width, minHeight: 360)
        }
        .defaultSize(width: AppConstants.Window.width, height: AppConstants.Window.height)
    }
}
