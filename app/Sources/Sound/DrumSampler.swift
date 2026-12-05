import AVFoundation
import AudioToolbox

/// The Mac's own drum sound (AppConstants.Sound): one one-shot per Rytm track, played through a pool of voices on
/// the default output. Used only when no MIDI output took a hit, so it never doubles the Rytm.
final class DrumSampler {
    private let engine = AVAudioEngine()
    private var players: [AVAudioPlayerNode] = []
    private var buffers: [AVAudioPCMBuffer?] = []
    private var nextVoice = 0
    /// Host time each voice starts at (0 = at once), so unschedule() finds the ones still waiting.
    private var startsAt = Array(repeating: UInt64(0), count: AppConstants.Sound.voices)
    private let lock = NSLock()
    /// What did not load, for the status line ("" = every sample is there).
    private(set) var problem = ""

    /// Loads the samples and starts the audio engine. A missing file only silences its track.
    init() {
        let folder = AppConstants.Sound.folder
        var missing: [String] = []
        buffers = AppConstants.Sound.rytmTrackFiles.map { name in
            let buffer = DrumSampler.load(folder.appendingPathComponent(name))
            if buffer == nil { missing.append(name) }
            return buffer
        }
        guard let format = buffers.compactMap({ $0?.format }).first else {
            problem = "Mac sound off: no samples in \(folder.path)"
            return
        }
        // a voice plays buffers of its connection format only: a sample in another format is left out
        for (i, b) in buffers.enumerated() where b != nil && b?.format != format {
            buffers[i] = nil
            missing.append(AppConstants.Sound.rytmTrackFiles[i])
        }
        if !missing.isEmpty { problem = "Mac sound: missing \(Set(missing).sorted().joined(separator: ", "))" }
        for _ in 0..<AppConstants.Sound.voices {
            let p = AVAudioPlayerNode()
            engine.attach(p)
            engine.connect(p, to: engine.mainMixerNode, format: format)
            players.append(p)
        }
        setBufferFrames(AppConstants.Sound.bufferFrames)
        do { try engine.start() } catch { problem = "Mac sound off: \(error.localizedDescription)" }
    }

    /// Plays a Rytm track's sample.
    /// - Parameters:
    ///   - track: Rytm track index (MappingConstants.rytmTracks)
    ///   - velocity: 1–127, sets the level
    ///   - at: when it sounds (systemUptime seconds, sample-accurate); nil = now
    func play(track: Int, velocity: Int, at: Double? = nil) {
        guard engine.isRunning, buffers.indices.contains(track), let buffer = buffers[track] else { return }
        let gain = pow(Double(clamp(velocity, 0, 127)) / 127, AppConstants.Sound.velocityCurve)
        let start = at.map(HostClock.hostTime)
        lock.withLock {
            let v = nextVoice, voice = players[v]
            nextVoice = (nextVoice + 1) % players.count
            voice.stop()   // the oldest voice: its tail is cut, a scheduled buffer would otherwise wait behind it
            voice.volume = Float(gain)
            voice.scheduleBuffer(buffer, at: nil)
            voice.play(at: start.map { AVAudioTime(hostTime: $0) })
            startsAt[v] = start ?? 0
        }
    }

    /// Silences every voice that has not started yet (a released roll's next repeat).
    func unschedule() {
        let now = mach_absolute_time()
        lock.withLock {
            for (v, start) in startsAt.enumerated() where start > now {
                players[v].stop()
                startsAt[v] = 0
            }
        }
    }

    private static func load(_ url: URL) -> AVAudioPCMBuffer? {
        guard let file = try? AVAudioFile(forReading: url),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buffer)) != nil else { return nil }
        return buffer
    }

    /// A small device buffer keeps hit latency and roll-step jitter to a few ms (the default is ~512 frames).
    private func setBufferFrames(_ frames: UInt32) {
        guard let unit = engine.outputNode.audioUnit else { return }
        var value = frames
        AudioUnitSetProperty(unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, &value,
                             UInt32(MemoryLayout<UInt32>.size))
    }
}
