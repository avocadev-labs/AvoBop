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
        static let selectOnHit = "selectOnHit"
        static let soundListening = "soundListening"
        static let soundDevice = "soundDeviceUID"
        static let soundChannel = "soundChannel"
        static let soundThreshold = "soundThresholdDb"
        static let soundWindow = "soundWindowMs"
    }

    /// Selecting the pad's stored slots (Program Change 0–3; measured 2026-11-05 on firmware 3.0.3: channels 1 and 16
    /// both work, the manual names none).
    enum Pad {
        static let programChannel = 1
        static let programSettleSeconds = 0.3   // then the read-back that confirms the switch
        static let editGapSeconds = 0.002       // between live edits of a long write (the Native profile)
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
        static let strikeFlashSeconds = 0.18   // a quadrant flashes this long on a strike or roll repeat
        static let rollFlashLevel = 0.4        // a roll repeat flashes at this fraction of a strike
        static let strikeReadSeconds = 3.0     // the last strike velocity reads as current this long, then dims
        static let auditionGapSeconds = 0.15   // edits audition at most this often
        static let tapSeconds = 0.06           // a simulated TAP: strike, pressure spike, release
        static let holdSeconds = 1.4           // a simulated HOLD: strike, pressure ramp, release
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
        /// What TRIGGER (per quadrant) and the top bar (per kit) may set; a quadrant's stop level keeps the
        /// default gap below its start level.
        static let thresholdRange = 0.05...0.95
        static let holdMsRange = 40...600
        static let tempoRange = 40.0...300.0
        static let hysteresis = startPressure - stopPressure
    }

    /// The hits the app plays itself (auditions, TEST TAP / HOLD, the PLAYING tiles).
    enum Audition {
        static let velocity = 100
        static let holdVelocity = 90
        static let holdPressure = 0.85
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

    /// The SOUND tab's detector (D20): did each strike come back as sound on an audio input?
    enum SoundCheck {
        /// Frames per level slice: 1.3 ms at 48 kHz, the timing resolution of a detected sound.
        static let sliceFrames = 64
        /// Largest callback the capture buffers take.
        static let maxFrames = 8192
        /// Slices kept between two UI reads (~5 s at 48 kHz) so a stalled window never grows the buffer.
        static let keptFrames = 4000
        /// Input still arriving after a strike's window closes (capture buffer + UI read period).
        static let slackSeconds = 0.06
        static let thresholdRange = -80.0 ... -6.0
        static let windowMsRange = 50.0 ... 1000.0
        /// The level meter's bottom (dBFS).
        static let meterFloorDb = -80.0
    }

    enum Window {
        static let width = 1220.0
        static let height = 760.0
    }
}
