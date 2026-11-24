import Foundation

/// Where LiveEngine's messages go. Times are systemUptime seconds; nil = now.
protocol LiveOutput: AnyObject {
    /// Sends wire bytes to the MIDI output.
    /// - Returns: false when no output took them
    func send(_ bytes: [UInt8], at: Double?) -> Bool
    /// Plays a Rytm track's hit on the Mac (a note no output took).
    func play(track: Int, velocity: Int, at: Double?)
    /// Drops everything sent or played with a time still in the future.
    func unschedule()
}

/// No port, no sound (the snapshot demo).
final class SilentOutput: LiveOutput {
    func send(_ bytes: [UInt8], at: Double?) -> Bool { false }
    func play(track: Int, velocity: Int, at: Double?) {}
    func unschedule() {}
}
