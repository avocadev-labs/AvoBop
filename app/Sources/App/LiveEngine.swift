import Foundation

/// When a row last sent, what, and whether an output took it.
struct RowFlash: Equatable {
    let at: Double
    let value: Int
    let delivered: Bool
}

/// What the live view shows: source values per quadrant, held state, hit times and row flashes.
struct LiveSnapshot: Equatable {
    var sources = Array(repeating: SourceValues(), count: 4)
    var held = [false, false, false, false]
    var hitAt = Array(repeating: -Double.infinity, count: 4)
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

    /// True while something is still fading (the view must keep refreshing).
    var isAnimating: Bool {
        flashes.values.contains { time - $0.at < AppConstants.Timing.flashSeconds }
            || (0..<4).contains { !held[$0] && time - hitAt[$0] < AppConstants.Timing.velocityHoldSeconds + AppConstants.Timing.velocityFadeSeconds }
    }

    static func now() -> Double { ProcessInfo.processInfo.systemUptime }
}

/// Runs the MappingEngine on its own serial queue (BopPad hits never wait for the UI), sends what it produces and
/// keeps a snapshot for the view to read.
final class LiveEngine {
    private let queue = DispatchQueue(label: "avobop.engine", qos: .userInteractive)
    private let engine: MappingEngine
    private let send: ([UInt8]) -> Bool
    private let lock = NSLock()
    private var snapshot = LiveSnapshot()
    private var ticker: DispatchSourceTimer?

    /// - Parameters:
    ///   - preset: the starting preset
    ///   - catalog: parameter databases
    ///   - send: delivers wire bytes; returns false when no output took them
    init(preset: Preset, catalog: ParamCatalog, send: @escaping ([UInt8]) -> Bool) {
        engine = MappingEngine(preset: preset, catalog: catalog)
        self.send = send
        let t = DispatchSource.makeTimerSource(queue: queue)
        let interval = AppConstants.Timing.tickMs / 1000
        t.schedule(deadline: .now() + interval, repeating: interval)
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        ticker = t
    }

    deinit { ticker?.cancel() }

    /// One channel message from the pad.
    func input(_ bytes: [UInt8]) {
        queue.async { [self] in deliver(engine.route(bytes).out) }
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

    private func tick() {
        guard engine.isSmoothing else { return }
        deliver(engine.tick(AppConstants.Timing.tickMs))
    }

    private func deliver(_ out: [OutMessage]) {
        let now = LiveSnapshot.now()
        var flashes: [RowID: RowFlash] = [:]
        var hits: [Int] = []
        for m in out {
            let delivered = send(m.bytes)
            guard let q = m.quadrant else { continue }
            // a trigger row lights for whatever its hit sent: a note, or a D-Thing action (Start, Stop, Fill's CC)
            let isHit = m.slot == nil && m.bytes[0] & 0xF0 != 0x80
            if isHit { hits.append(q) }
            if m.slot != nil || isHit { flashes[RowID(quadrant: q, slot: m.slot)] = RowFlash(at: now, value: m.value, delivered: delivered) }
        }
        let sources = engine.sources, held = engine.heldPerQuad.map { $0 > 0 }
        lock.withLock {
            snapshot.sources = sources
            snapshot.held = held
            for q in hits { snapshot.hitAt[q] = now }
            snapshot.flashes.merge(flashes) { $1 }
        }
    }
}
