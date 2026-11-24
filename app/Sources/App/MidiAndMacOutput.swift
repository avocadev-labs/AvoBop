import Foundation

/// The app's output: the MIDI port, with the Mac's drum sound as the fallback when no port took a note.
final class MidiAndMacOutput: LiveOutput {
    private let io: MidiIO
    private let sampler: DrumSampler

    /// - Parameters:
    ///   - io: CoreMIDI
    ///   - sampler: the Mac's sound
    init(io: MidiIO, sampler: DrumSampler) {
        self.io = io
        self.sampler = sampler
    }

    func send(_ bytes: [UInt8], at: Double?) -> Bool { io.send(bytes, at: at) }

    func play(track: Int, velocity: Int, at: Double?) { sampler.play(track: track, velocity: velocity, at: at) }

    func unschedule() {
        io.flushScheduled()
        sampler.unschedule()
    }
}
