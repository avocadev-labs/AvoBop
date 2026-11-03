import Foundation

/// Tunables and facts of the app (not of the mapping contract, which lives in MappingConstants).
enum AppConstants {
    static let bundleId = "com.avocado.avobop"
    static let presetExtension = ".avobop.json"
    /// The same folder the Max device uses, so presets are shared.
    static var presetsFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/AVO BOP/Presets", isDirectory: true)
    }

    enum DefaultsKey {
        static let lastPreset = "lastPresetPath"
        static let output = "outputName"
    }

    /// The pad as found on 2026-11-04 (firmware 3.0.3): A–D send notes 3/1/0/4 on channel 14, which are the Rytm
    /// AUTO-channel trigs of CP, SD, BD and BT. A first launch maps the quadrants to those tracks.
    enum FirstLaunch {
        static let name = "BopPad Rytm"
        static let padChannel = 14
        static let padNotes = [3, 1, 0, 4]
        static let instruments = [3, 1, 0, 4]   // CP SD BD BT
    }

    /// Timing of the live view and the engine.
    enum Timing {
        static let refreshHz = 30.0
        static let tickMs = 10.0               // smoothing tick (one contract step)
        static let flashSeconds = 0.35         // a row glows this long after its message went out
        static let velocityHoldSeconds = 0.15  // a hit's meter stays full this long, then fades
        static let velocityFadeSeconds = 0.6
        static let rescanSeconds = 2.0         // MIDI ports are re-found this often besides setup notifications
        static let probeTimeoutSeconds = 4.0
    }

    enum Window {
        static let width = 980.0
        static let height = 640.0
    }
}
