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
    /// Last time a quadrant sounded (its strike or a roll repeat): drives the velocity fade and the flash.
    var hitAt = Array(repeating: -Double.infinity, count: 4)
    /// Last strike only (never a roll repeat), its velocity 1–127, and how many strikes so far.
    var strikeAt = Array(repeating: -Double.infinity, count: 4)
    var strikeVelocity = [0, 0, 0, 0]
    var strikeCount = [0, 0, 0, 0]
    /// The pressure roll is repeating now.
    var rolling = [false, false, false, false]
    /// Roll repeats since the quadrant's last strike (0 = that strike stayed one hit).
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
/// keeps a snapshot for the view to read. Adds the pressure roll's repeats (D16) after the hits.
final class LiveEngine {
    /// A roll repeat already handed to the output with a future time: kept until it is due, so a release can
    /// unschedule it and the other quadrants' repeats can be handed out again.
    private struct Scheduled {
        let quadrant: Int
        let at: Double
        let messages: [OutMessage]
    }

    private let queue = DispatchQueue(label: "avobop.engine", qos: .userInteractive)
    private let engine: MappingEngine
    private let output: LiveOutput
    private let lock = NSLock()
    private var snapshot = LiveSnapshot()
    /// The Expression Lab's measurements (D19); read only while the EXPRESSION tab shows.
    private var lab = ExpressionLab()
    private var ticker: DispatchSourceTimer?
    private var roll = PressureRoll(origin: LiveSnapshot.now())
    private var scheduled: [Scheduled] = []
    /// One-shot, rescheduled to the roll's next wake (a lookahead before the grid line).
    private let rollTimer: DispatchSourceTimer

    /// - Parameters:
    ///   - preset: the starting preset
    ///   - catalog: parameter databases
    ///   - output: the MIDI port and the Mac's sound
    init(preset: Preset, catalog: ParamCatalog, output: LiveOutput) {
        engine = MappingEngine(preset: preset, catalog: catalog)
        self.output = output
        roll.configure(from: preset)
        rollTimer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        let t = DispatchSource.makeTimerSource(queue: queue)
        let interval = AppConstants.Timing.tickMs / 1000
        t.schedule(deadline: .now() + interval, repeating: interval)
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        ticker = t
        rollTimer.setEventHandler { [weak self] in self?.rollWake() }
        rollTimer.resume()
    }

    deinit {
        ticker?.cancel()
        rollTimer.cancel()
    }

    /// One channel message from the pad (or a gesture the app plays, which takes the very same path). Its hit goes
    /// out at once; the roll only follows it.
    /// - Parameters:
    ///   - bytes: a complete channel message
    ///   - delay: seconds from now (0 = at once)
    ///   - arrival: the pad message's CoreMIDI arrival (systemUptime seconds); nil = now (the app's own gestures)
    func input(_ bytes: [UInt8], after delay: Double = 0, arrival: Double? = nil) {
        let run = { [self] in
            let now = LiveSnapshot.now()
            lab.receive(bytes, arrivedAt: arrival ?? now, now: now)
            let routed = engine.route(bytes)
            if let q = routed.quadrant { followRoll(q, bytes) }   // a release unschedules before its note-off leaves
            deliver(routed.out)
            rollWake()
        }
        if delay > 0 { queue.asyncAfter(deadline: .now() + delay, execute: run) } else { queue.async(execute: run) }
    }

    /// An edited preset: applied without ending held notes. A quadrant whose roll was switched off stops rolling;
    /// new thresholds, hold times and tempo apply to the next wake.
    func update(_ preset: Preset) {
        queue.async { [self] in
            engine.update(preset)
            roll.configure(from: preset)
            for q in 0..<4 where !rollsOn(q) { stopRoll(q) }
            rollWake()
        }
    }

    /// A newly loaded preset: sounding notes end first.
    func load(_ preset: Preset) {
        queue.async { [self] in
            stopAllRolls()
            roll.configure(from: preset)
            deliver(engine.load(preset))
            rollWake()
        }
    }

    /// Note-offs for everything sounding.
    func panic() {
        queue.async { [self] in
            stopAllRolls()
            deliver(engine.allNotesOff())
            rollWake()
        }
    }

    /// The Expression Lab's view of the last seconds (waits for the engine queue: call at the view's refresh rate).
    func readLab() -> LabSnapshot {
        queue.sync {
            let now = LiveSnapshot.now()
            lab.refresh(at: now)
            return lab.snapshot(at: now)
        }
    }

    /// New per-quadrant calibration and gesture thresholds, applied from the next message.
    func configureExpression(_ settings: [ExpressionInput.QuadrantSettings]) {
        queue.async { [self] in lab.configure(settings) }
    }

    func resetLabRanges(_ q: Int) {
        queue.async { [self] in lab.resetRanges(q) }
    }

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

    // MARK: pressure roll (D16)

    private func rollsOn(_ q: Int) -> Bool { engine.preset.target == .rytm && engine.preset.quadrants[q].roll }

    /// Feeds the roll what the engine just read from quadrant q: a hit, the end of its last note, or its pressure.
    private func followRoll(_ q: Int, _ bytes: [UInt8]) {
        guard rollsOn(q) else { stopRoll(q); return }
        let now = LiveSnapshot.now(), kind = bytes[0] & 0xF0
        if kind == 0x90 && bytes.count > 2 && bytes[2] > 0 {
            stopRoll(q)   // a new strike: its own hit replaces a repeat that was about to sound
            roll.strike(q, at: now)
        } else if kind == 0x80 || kind == 0x90 {
            if engine.heldPerQuad[q] == 0 { stopRoll(q) }
        } else { roll.pressure(q, engine.sources[q].pressure, at: now) }
    }

    /// Ends quadrant q's roll; a repeat of it already handed out with a future time is taken back.
    private func stopRoll(_ q: Int) {
        roll.release(q)
        let now = LiveSnapshot.now()
        scheduled.removeAll { $0.at <= now }
        guard scheduled.contains(where: { $0.quadrant == q }) else { return }
        // the outputs can only drop everything pending: hand the other quadrants' repeats out again
        output.unschedule()
        scheduled.removeAll { $0.quadrant == q }
        for s in scheduled { send(s.messages, at: s.at) }
    }

    private func stopAllRolls() {
        roll.cancelAll()
        if !scheduled.isEmpty { output.unschedule() }
        scheduled = []
    }

    /// Hands out the repeats due within the lookahead, timed to their grid lines, and sets the next wake.
    private func rollWake() {
        let now = LiveSnapshot.now()
        scheduled.removeAll { $0.at <= now }
        for hit in roll.wake(at: now) {
            let messages = repeatMessages(hit)
            scheduled.append(Scheduled(quadrant: hit.quadrant, at: hit.at, messages: messages))
            deliver(messages, at: hit.at)
        }
        let rolling = (0..<4).map(roll.isRolling)
        lock.withLock { snapshot.rolling = rolling }
        guard let next = roll.nextWake(after: now) else { rollTimer.schedule(deadline: .distantFuture); return }
        rollTimer.schedule(deadline: .now() + max(0, next - now), leeway: .microseconds(200))
    }

    /// One repeat = the quadrant's trigger note again: off (the held one) then on, so every on has one off.
    private func repeatMessages(_ hit: RollHit) -> [OutMessage] {
        let target = engine.routing.triggerTarget(engine.preset, hit.quadrant)
        guard target.channel >= 1 else { return [] }
        let ch = UInt8(target.channel - 1), note = UInt8(target.note)
        return [OutMessage(channel: target.channel, bytes: [0x80 + ch, note, 0], quadrant: hit.quadrant, slot: nil, value: 0),
                OutMessage(channel: target.channel, bytes: [0x90 + ch, note, UInt8(hit.velocity)], quadrant: hit.quadrant,
                           slot: nil, value: hit.velocity)]
    }

    // MARK: output

    /// Sends messages to the MIDI output, or plays their note-ons on the Mac when no output took them.
    /// - Returns: whether the MIDI output took each message
    @discardableResult
    private func send(_ out: [OutMessage], at: Double?) -> [Bool] {
        out.map { m in
            let delivered = output.send(m.bytes, at: at)
            if !delivered { playOnMac(m, at: at) }
            return delivered
        }
    }

    /// The Mac's own sound for a note-on (Rytm target only: a D-Thing step has no sample).
    private func playOnMac(_ m: OutMessage, at: Double?) {
        guard let q = m.quadrant, engine.preset.target == .rytm, m.bytes.count > 2,
              m.bytes[0] & 0xF0 == 0x90, m.bytes[2] > 0 else { return }
        output.play(track: engine.preset.quadrants[q].instrument, velocity: Int(m.bytes[2]), at: at)
    }

    /// Sends messages and records what the tabs show. Only roll repeats carry a time (`at`); strikes are counted
    /// by the engine at their note-on, so a D-Thing action's extra messages never count twice.
    private func deliver(_ out: [OutMessage], at: Double? = nil) {
        let now = LiveSnapshot.now(), shown = at ?? now
        var flashes: [RowID: RowFlash] = [:]
        var hits: [Int] = []
        for (m, delivered) in zip(out, send(out, at: at)) {
            guard let q = m.quadrant else { continue }
            // a trigger row lights for whatever its hit sent: a note, or a D-Thing action (Start, Stop, Fill's CC)
            let isHit = m.slot == nil && m.bytes[0] & 0xF0 != 0x80
            if isHit { hits.append(q) }
            if m.slot != nil || isHit { flashes[RowID(quadrant: q, slot: m.slot)] = RowFlash(at: shown, value: m.value, delivered: delivered) }
        }
        let sources = engine.sources, held = engine.heldPerQuad.map { $0 > 0 }, strikes = engine.strikeCount
        lock.withLock {
            snapshot.sources = sources
            snapshot.held = held
            for q in hits { snapshot.hitAt[q] = shown }
            for q in 0..<4 where strikes[q] != snapshot.strikeCount[q] {
                snapshot.strikeAt[q] = now
                snapshot.hitAt[q] = now
                snapshot.strikeVelocity[q] = Int((sources[q].velocity * 127).rounded())
                snapshot.strikeCount[q] = strikes[q]
                snapshot.rollRepeats[q] = 0
            }
            if at != nil { for q in Set(hits) { snapshot.rollRepeats[q] += 1 } }
            snapshot.flashes.merge(flashes) { $1 }
        }
    }
}
