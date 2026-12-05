import Foundation

/// The loudest sample of a short slice of input (one capture chunk), on the engine's clock.
struct LevelFrame: Equatable {
    /// When the slice starts (systemUptime seconds).
    let time: Double
    /// Peak absolute sample, 0–1 (above 1 = clipping).
    let peak: Float
}

/// How the detector decides that a sound started and that it belongs to a strike (D20).
struct SoundCheckSettings: Equatable {
    /// A slice quieter than this never starts a sound.
    var thresholdDb = -45.0
    /// A sound starts when a slice is this much louder than the decaying envelope (a retrigger over a ringing tail).
    var jumpDb = 6.0
    /// The envelope's fall: a ringing tail lets the next hit count once it decayed by `jumpDb`.
    var releaseDbPerSecond = 60.0
    /// A sound this long after a strike still answers it.
    var windowMs = 250.0
    /// Capture timestamps can sit slightly before the MIDI send time: a sound this early still counts.
    var earlyMs = 3.0
    /// After a sound starts, a second start this soon is the same attack.
    var refractoryMs = 30.0
    /// The loudest slice this long after a start is the sound's peak.
    var peakMs = 20.0
}

/// What became of one strike.
enum SoundOutcome: Equatable {
    case waiting
    case heard(latencyMs: Double, peakDb: Double)
    case silent
}

/// One strike and its outcome, for the log.
struct StrikeSound: Equatable {
    let quadrant: Int
    let at: Double
    var outcome: SoundOutcome
}

/// A quadrant's tally since the last reset.
struct QuadrantSoundStats: Equatable {
    var heard = 0
    var silent = 0
    var latencySumMs = 0.0
    var last: StrikeSound?

    /// Mean strike-to-sound time of the heard strikes, nil before the first.
    var meanLatencyMs: Double? { heard > 0 ? latencySumMs / Double(heard) : nil }
}

/// Decides, for every strike sent out, whether sound came back on the input (D20). Pure: fed with strikes and
/// level slices in any order (a strike may be learned after the slices that answer it), read with `evaluate`.
/// One mono input cannot tell sources apart: a sound answers every strike whose window it falls in.
struct SoundCheck {
    private struct Onset {
        let time: Double
        var peakDb: Double
        var claimed = false
    }

    var settings = SoundCheckSettings()
    private(set) var quadrants = Array(repeating: QuadrantSoundStats(), count: 4)
    /// Resolved strikes, newest first (at most `logLength`).
    private(set) var log: [StrikeSound] = []
    /// Sounds no strike asked for (another source, or a strike the app never saw).
    private(set) var strays = 0
    /// The last slice's level and the envelope, in dBFS (for the meter).
    private(set) var levelDb = SoundCheck.floorDb
    private(set) var envelopeDb = SoundCheck.floorDb

    static let floorDb = -120.0
    static let logLength = 12
    /// Onsets are kept this long after their window could have claimed them (strikes may arrive late).
    private static let keepSeconds = 2.0

    private var pending: [StrikeSound] = []
    private var onsets: [Onset] = []
    private var lastTime = -Double.infinity
    private var lastOnset = -Double.infinity

    /// - Parameter settings: thresholds and window
    init(settings: SoundCheckSettings = SoundCheckSettings()) { self.settings = settings }

    /// A strike left for the instrument.
    /// - Parameters:
    ///   - quadrant: 0–3
    ///   - at: the note-on's send time (systemUptime seconds)
    mutating func strike(_ quadrant: Int, at: Double) {
        guard quadrants.indices.contains(quadrant) else { return }
        pending.append(StrikeSound(quadrant: quadrant, at: at, outcome: .waiting))
        quadrants[quadrant].last = pending.last
    }

    /// Input slices in time order: tracks the envelope and finds where sounds start.
    mutating func audio(_ frames: [LevelFrame]) {
        for f in frames {
            let db = SoundCheck.decibels(f.peak)
            let dt = lastTime.isFinite ? max(0, f.time - lastTime) : 0
            let decayed = max(SoundCheck.floorDb, envelopeDb - settings.releaseDbPerSecond * dt)
            let attack = db >= settings.thresholdDb && db >= decayed + settings.jumpDb
            if attack && f.time - lastOnset >= settings.refractoryMs / 1000 {
                onsets.append(Onset(time: f.time, peakDb: db))
                lastOnset = f.time
            } else if let i = onsets.indices.last, f.time - onsets[i].time <= settings.peakMs / 1000 {
                onsets[i].peakDb = max(onsets[i].peakDb, db)
            }
            envelopeDb = max(decayed, db)
            levelDb = db
            lastTime = f.time
        }
    }

    /// Resolves strikes whose window has passed (or that a sound already answered) and counts stray sounds.
    /// - Parameter now: the current time; `slack` seconds of input must still arrive after a window closes
    mutating func evaluate(now: Double, slack: Double = 0.06) {
        let window = settings.windowMs / 1000, early = settings.earlyMs / 1000
        var still: [StrikeSound] = []
        for var s in pending {
            if let i = onsets.firstIndex(where: { $0.time >= s.at - early && $0.time <= s.at + window }),
               now >= onsets[i].time + settings.peakMs / 1000 || now >= s.at + window + slack {
                onsets[i].claimed = true
                s.outcome = .heard(latencyMs: max(0, onsets[i].time - s.at) * 1000, peakDb: onsets[i].peakDb)
                record(s)
            } else if now >= s.at + window + slack {
                s.outcome = .silent
                record(s)
            } else { still.append(s) }
        }
        pending = still
        // a sound no strike can claim any more: its window (seen from a strike just before it) has passed
        let oldestPending = pending.map(\.at).min() ?? .infinity
        for i in onsets.indices where !onsets[i].claimed && onsets[i].time + early < oldestPending
            && now >= onsets[i].time + window + slack {
            onsets[i].claimed = true
            strays += 1
        }
        onsets.removeAll { $0.claimed && now - $0.time > window + SoundCheck.keepSeconds }
    }

    /// Clears the tallies, the log and anything waiting; the envelope keeps following the input.
    mutating func reset() {
        quadrants = Array(repeating: QuadrantSoundStats(), count: 4)
        log = []
        strays = 0
        pending = []
        for i in onsets.indices { onsets[i].claimed = true }
    }

    /// - Parameter peak: linear sample peak
    /// - Returns: dBFS, never below `floorDb`
    static func decibels(_ peak: Float) -> Double {
        peak > 0 ? max(floorDb, 20 * log10(Double(peak))) : floorDb
    }

    private mutating func record(_ s: StrikeSound) {
        switch s.outcome {
        case .heard(let latency, _):
            quadrants[s.quadrant].heard += 1
            quadrants[s.quadrant].latencySumMs += latency
        case .silent: quadrants[s.quadrant].silent += 1
        case .waiting: return
        }
        if let last = quadrants[s.quadrant].last, last.at <= s.at { quadrants[s.quadrant].last = s }
        log.insert(s, at: 0)
        if log.count > SoundCheck.logLength { log.removeLast(log.count - SoundCheck.logLength) }
    }
}
