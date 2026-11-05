import Foundation

/// Tunables and facts of the app (not of the mapping contract, which lives in MappingConstants).
enum AppConstants {
    static let bundleId = "com.avocado.avobop"
    static let presetExtension = ".avobop.json"
    /// The same folder the Max device uses, so presets are shared.
    static var presetsFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/AVO BOP/Presets", isDirectory: true)
    }

    /// Copies of pad slots taken before STORE overwrites them.
    static var backupsFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/AVO BOP/Backups", isDirectory: true)
    }

    enum DefaultsKey {
        /// The file of the last preset, before preset ids (read once, so an older install starts where it was).
        static let lastPreset = "lastPresetPath"
        static let lastPresetId = "lastPresetId"
    }

    /// Selecting the pad's stored slots (Program Change 0–3; measured 2026-11-05 on firmware 3.0.3: channels 1 and 16
    /// both work, the manual names none).
    enum Pad {
        static let programChannel = 1
        static let programSettleSeconds = 0.3   // then the read-back that confirms the switch
    }

    /// The OSC link to the AVO BOP Max device (docs/LINK.md; same values as link/main.swift).
    enum Link {
        static let listenPort: UInt16 = 47480   // device -> app
        static let replyPort: UInt16 = 47481    // app -> device
        static let statusSeconds = 1.0
        static let fragmentBytes = 120          // SysEx bytes per datagram, small for Max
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
        static let width = 1220.0
        static let height = 640.0
    }
}
