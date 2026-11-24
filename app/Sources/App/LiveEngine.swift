import Foundation

/// When a row last sent, what, and whether an output took it.
struct RowFlash: Equatable {
    let at: Double
    let value: Int
    let delivered: Bool
}

/// What both tabs show: source values per quadrant, held state, strikes, rolls and row flashes. One snapshot from
/// one engine, so TRIGGER and PLAYING always agree.
struct LiveSnapshot: Equatable {
    var sources = Array(repeating: SourceValues(), count: 4)
    var held = [false, false, false, false]
    /// Last time a quadrant sounded (its strike or a roll repeat): drives the velocity fade.
    var hitAt = Array(repeating: -Double.infinity, count: 4)
    /// Last strike only (never a roll repeat), its velocity 1–127, and how many strikes so far.
    var strikeAt = Array(repeating: -Double.infinity, count: 4)
    var strikeVelocity = [0, 0, 0, 0]
    var strikeCount = [0, 0, 0, 0]
    /// The pressure roll is repeating now.
    var rolling = [false, false, false, false]
    /// Roll repeats since the quadrant's last strike (0 = that strike was a single hit).
    var rollRepeats = [0, 0, 0, 0]
    var flashes: [RowID: RowFlash] = [:]
    /// The clock the snapshot was read at (seconds since boot).
    var time = 0.0

    /// Meter value 0–1 of a gesture on a quadrant. A hit's velocity stays up while held, then fades.
    func meter(_ q: Int, _ source: ModSource) -> Double {
        let value = sources[q][source]
        guard source == .velocity else { return value }
        if held[q] { return value }
        let age = time - hitAt[q] - AppConstants.Timing.velocityHoldSeconds
        return value * clamp(1 - age / AppConstants.Timing.velocityFadeSeconds, 0, 1)
    }

    /// Glow 0–1 of a row: 1 right after it sent, 0 after the flash time.
    func flash(_ row: RowID) -> Double {
        guard let f = flashes[row] else { return 0 }
        return clamp(1 - (time - f.at) / AppConstants.Timing.flashSeconds, 0, 1)
    }

    /// Glow 0–1 of a quadrant's flash: full on a strike, softer on a roll repeat so strikes stand out in a roll.
    func strikeFlash(_ q: Int) -> Double {
        let fade = { (at: Double) in clamp(1 - (time - at) / AppConstants.Timing.strikeFlashSeconds, 0, 1) }
        return max(fade(strikeAt[q]), AppConstants.Timing.rollFlashLevel * fade(hitAt[q]))
    }

    /// True while the last strike velocity is fresh enough to read as current.
    func strikeIsFresh(_ q: Int) -> Bool { time - strikeAt[q] < AppConstants.Timing.strikeReadSeconds }

    /// True while something is still fading (the view must keep refreshing).
    var isAnimating: Bool {
        flashes.values.contains { time - $0.at < AppConstants.Timing.flashSeconds }
            || (0..<4).contains { q in
                held[q] || time - hitAt[q] < AppConstants.Timing.velocityHoldSeconds + AppConstants.Timing.velocityFadeSeconds
                    || time - strikeAt[q] < AppConstants.Timing.strikeReadSeconds + 0.1
            }
    }

    static func now() -> Double { ProcessInfo.processInfo.systemUptime }
}

/// Runs the MappingEngine on its own serial queue (BopPad hits never wait for the UI), sends what it produces and
/// keeps a snapshot for the view to read. There is one per app: every tab reads it, none owns it.
final class LiveEngine {
    private let queue = DispatchQueue(label: "avobop.engine", qos: .userInteractive)
    private let engine: MappingEngine
    private let send: ([UInt8]) -> Bool
    private let lock = NSLock()
    private var snapshot = LiveSnapshot()
    private var ticker: DispatchSourceTimer?
    private var lastTick: Double?

    /// - Parameters:
    ///   - preset: the starting preset
    ///   - catalog: parameter databases
    ///   - send: delivers wire bytes; returns false when no output took them
    init(preset: Preset, catalog: ParamCatalog, send: @escaping ([UInt8]) -> Bool) {
        engine = MappingEngine(preset: preset, catalog: catalog)
        self.send = send
        let t = DispatchSource.makeTimerSource(queue: queue)
        let interval = AppConstants.Timing.engineTickMs / 1000
        t.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(1))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        ticker = t
    }

    deinit { ticker?.cancel() }

    /// One channel message from the pad (or a simulated gesture, which takes the very same path).
    /// - Parameters:
    ///   - bytes: a complete channel message
    ///   - delay: seconds from now (0 = at once)
    func input(_ bytes: [UInt8], after delay: Double = 0) {
        guard delay > 0 else { queue.async { [self] in deliver(engine.route(bytes).out) }; return }
        queue.asyncAfter(deadline: .now() + delay) { [self] in deliver(engine.route(bytes).out) }
    }

    /// An edited preset: applied without ending held notes.
    func update(_ preset: Preset) { queue.async { [self] in engine.update(preset) } }

    /// A newly loaded preset: sounding notes end first.
    func load(_ preset: Preset) { queue.async { [self] in deliver(engine.load(preset)) } }

    /// Note-offs for everything sounding.
    func panic() { queue.async { [self] in deliver(engine.allNotesOff()) } }

    /// The latest snapshot, stamped with the current time.
    func read() -> LiveSnapshot {
        var s = lock.withLock { snapshot }
        s.time = LiveSnapshot.now()
        return s
    }

    /// Advances by the time that really passed: a late timer under load must not slow rolls or glides down.
    private func tick() {
        let now = LiveSnapshot.now()
        let dtMs = lastTick.map { min((now - $0) * 1000, AppConstants.Timing.maxTickMs) } ?? AppConstants.Timing.engineTickMs
        lastTick = now
        guard engine.needsTick else { return }
        deliver(engine.tick(dtMs))
    }

    private func deliver(_ out: [OutMessage]) {
        let now = LiveSnapshot.now()
        var flashes: [RowID: RowFlash] = [:]
        var hits: [Int] = [], repeats: [Int] = []
        for m in out {
            let delivered = send(m.bytes)
            guard let q = m.quadrant else { continue }
            // a trigger row lights for whatever its hit sent: a note, or a D-Thing action (Start, Stop, Fill's CC)
            let isHit = m.slot == nil && m.bytes[0] & 0xF0 != 0x80
            if isHit { hits.append(q) }
            if isHit && m.isRoll { repeats.append(q) }
            if m.slot != nil || isHit { flashes[RowID(quadrant: q, slot: m.slot)] = RowFlash(at: now, value: m.value, delivered: delivered) }
        }
        let sources = engine.sources, held = engine.heldPerQuad.map { $0 > 0 }, rolling = engine.rolling
        let strikes = engine.strikeCount
        lock.withLock {
            snapshot.sources = sources
            snapshot.held = held
            snapshot.rolling = rolling
            for q in hits { snapshot.hitAt[q] = now }
            for q in 0..<4 where strikes[q] != snapshot.strikeCount[q] {
                snapshot.strikeAt[q] = now
                snapshot.hitAt[q] = now
                snapshot.strikeVelocity[q] = Int((sources[q].velocity * 127).rounded())
                snapshot.strikeCount[q] = strikes[q]
                snapshot.rollRepeats[q] = 0
            }
            for q in repeats { snapshot.rollRepeats[q] += 1 }
            snapshot.flashes.merge(flashes) { $1 }
        }
    }
}
