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

    /// Pressure roll (D16). The app has no clock of its own, so the roll grid runs at this tempo from app start.
    enum Roll {
        static let bpm = 140.0
        static let stepsPerBeat = 4.0              // 1/16 notes
        /// A hit must stay held this long before pressure may start a roll, so a hard short strike stays one hit.
        static let armSeconds = 0.15
        /// Smoothed pressure (0–1) that starts a roll, and the lower level that pauses it (hysteresis).
        static let startPressure = 0.25
        static let stopPressure = 0.12
        /// Pressure smoothing time constant: filters a strike's pressure spike, keeps the dynamics gliding.
        static let smoothingSeconds = 0.04
        /// Repeat velocity at the stop pressure and at full pressure.
        static let minVelocity = 24
        static let maxVelocity = 127
        /// A repeat is decided this early and sent with its exact time (wake-up timers ran up to 15 ms late).
        static let lookaheadSeconds = 0.025
    }

    /// The Mac's own drum sound: plays a hit when no MIDI output took it (no Rytm connected), so the pad is
    /// playable on the computer and never doubles the hardware.
    enum Sound {
        /// The Rytm's own one-shots (mono 16-bit 48 kHz), as the SamplePad 4 card set keeps them.
        static var folder: URL {
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
                "Music/Music Production/Hardware/SamplePad4/Samples/Rytm Mono Short/card_drums", isDirectory: true)
        }
        /// One sample per Rytm track, in MappingConstants.rytmTracks order (the Rytm's INIT kit sounds).
        static let rytmTrackFiles = ["INITKICK.WAV", "INITSNAR.WAV", "INITRIM.WAV", "INITCLAP.WAV", "INITTOML.WAV",
                                     "INITTOML.WAV", "INITTOMH.WAV", "INITTOMH.WAV", "INITHATA.WAV", "INITHATO.WAV",
                                     "INITCRAS.WAV", "INITCOWB.WAV"]
        /// Voices that may sound at once; the oldest is cut when a new hit needs one.
        static let voices = 16
        /// Output buffer in frames: small, so hits and roll steps leave on time (~2.7 ms at 48 kHz).
        static let bufferFrames: UInt32 = 128
        /// Gain = (velocity / 127) ^ this: a light tap is clearly quieter than a hard one.
        static let velocityCurve = 1.5
    }

    enum Window {
        static let width = 1220.0
        static let height = 640.0
    }
}
