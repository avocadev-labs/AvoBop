import Foundation

/// Pressure roll (D16): the gesture rule and the grid on PressureRoll with injected time, then the whole MIDI path
/// (LiveEngine: pad bytes in → hit + timed repeats out, Mac sound fallback) in real time with representative pad events.
enum RollTests {
    private typealias Step = (t: Double, apply: (inout PressureRoll) -> Void)
    private static let step = PressureRoll.Settings().stepSeconds
    private static let snare = 3   // quadrant D

    static func run(_ check: Check, catalog: ParamCatalog) {
        gestures(check)
        roll(check)
        neighbours(check)
        endToEnd(check, catalog)
    }

    // MARK: PressureRoll

    private static func gestures(_ check: Check) {
        let tap = simulate([(0.010, { $0.strike(snare, at: 0.010) }), (0.020, { $0.pressure(snare, 0.10, at: 0.020) }),
                            (0.050, { $0.pressure(snare, 0, at: 0.050) }), (0.080, { $0.release(snare) })], until: 1)
        check.eq(tap.count, 0, "a light tap plays no repeats")
        let hard = simulate([(0.010, { $0.strike(snare, at: 0.010) }), (0.012, { $0.pressure(snare, 1.0, at: 0.012) }),
                             (0.030, { $0.pressure(snare, 0.6, at: 0.030) }), (0.060, { $0.pressure(snare, 0.1, at: 0.060) }),
                             (0.090, { $0.pressure(snare, 0, at: 0.090) }), (0.120, { $0.release(snare) })], until: 1)
        check.eq(hard.count, 0, "a hard short strike (pressure spike) plays no repeats")
        let resting = simulate([(0.010, { $0.strike(snare, at: 0.010) }), (0.012, { $0.pressure(snare, 1.0, at: 0.012) }),
                                (0.050, { $0.pressure(snare, 0.05, at: 0.050) }), (1.0, { $0.release(snare) })], until: 1.2)
        check.eq(resting.count, 0, "a hard hit with the hand resting lightly stays one hit")
        let early = simulate([(0.010, { $0.strike(snare, at: 0.010) }), (0.012, { $0.pressure(snare, 0.9, at: 0.012) }),
                              (0.100, { $0.release(snare) })], until: 1)
        check.eq(early.count, 0, "pressure released before the arm time plays no repeats")
    }

    private static func roll(_ check: Check) {
        let held = simulate([(0.010, { $0.strike(snare, at: 0.010) }), (0.050, { $0.pressure(snare, 0.6, at: 0.050) }),
                             (1.000, { $0.release(snare) })], until: 1.5)
        let times = held.map(\.at)
        check.ok(times.count >= 7, "hit + held pressure rolls (\(times.count) repeats in 1 s)")
        check.ok((times.first ?? 0) >= 0.010 + AppConstants.Roll.armSeconds, "the first repeat comes after the arm time")
        check.ok(times.allSatisfy { abs(($0 / step).rounded() * step - $0) < 1e-6 }, "every repeat is on the 1/16 grid at 140 BPM")
        check.ok(zip(times, times.dropFirst()).allSatisfy { abs($1 - $0 - step) < 1e-6 }, "repeats are one 1/16 apart (\(step) s)")
        check.ok(held.allSatisfy { $0.wokeAt <= $0.at && $0.at - $0.wokeAt <= AppConstants.Roll.lookaheadSeconds + 1e-3 },
                 "each repeat is handed out ahead of its grid line, within the lookahead")
        check.ok(held.allSatisfy { $0.wokeAt <= 1.0 }, "release stops the roll (nothing handed out after it)")
        check.ok(Set(held.dropFirst().map(\.velocity)).count == 1, "steady pressure = steady level once settled")

        var ramp: [Step] = [(0.010, { $0.strike(snare, at: 0.010) })]
        for i in 0...20 {
            let t = 0.05 + Double(i) * 0.05, p = 0.3 + 0.7 * Double(i) / 20
            ramp.append((t, { $0.pressure(snare, p, at: t) }))
        }
        ramp.append((1.2, { $0.release(snare) }))
        let v = simulate(ramp, until: 1.5).map(\.velocity)
        check.ok(zip(v, v.dropFirst()).allSatisfy { $1 >= $0 }, "rising pressure = rising level, no jumps back: \(v)")
        check.ok((v.last ?? 0) - (v.first ?? 0) >= 40, "pressure spans the dynamics (\(v.first ?? 0) → \(v.last ?? 0))")
        check.ok(zip(v, v.dropFirst()).allSatisfy { $1 - $0 <= 20 }, "the level glides (no step over 20)")

        let pause = simulate([(0.010, { $0.strike(snare, at: 0.010) }), (0.050, { $0.pressure(snare, 0.6, at: 0.050) }),
                              (0.500, { $0.pressure(snare, 0.0, at: 0.500) }), (0.900, { $0.pressure(snare, 0.6, at: 0.900) }),
                              (1.300, { $0.release(snare) })], until: 1.5).map(\.at)
        check.ok(!pause.contains { $0 > 0.6 && $0 < 0.9 }, "easing off pauses the roll")
        check.ok(pause.contains { $0 > 0.9 && $0 <= 1.3 }, "pressing again resumes it while held")

        let restrike = simulate([(0.010, { $0.strike(snare, at: 0.010) }), (0.050, { $0.pressure(snare, 0.6, at: 0.050) }),
                                 (0.600, { $0.strike(snare, at: 0.600) }), (1.200, { $0.release(snare) })], until: 1.5).map(\.at)
        check.ok(!restrike.contains { $0 > 0.6 + AppConstants.Roll.lookaheadSeconds && $0 < 0.6 + AppConstants.Roll.armSeconds },
                 "a new strike restarts the gesture")
        check.ok(restrike.contains { $0 > 0.75 && $0 <= 1.2 }, "and its held pressure rolls again")
    }

    private static func neighbours(_ check: Check) {
        let both = simulate([(0.010, { $0.strike(snare, at: 0.010) }), (0.050, { $0.pressure(snare, 0.6, at: 0.050) }),
                             (0.500, { $0.strike(0, at: 0.500) }), (0.520, { $0.release(0) }),
                             (1.000, { $0.release(snare) })], until: 1.5)
        let times = both.map(\.at)
        check.ok(both.allSatisfy { $0.quadrant == snare }, "a tap on another quadrant adds no repeats")
        check.ok(zip(times, times.dropFirst()).allSatisfy { abs($1 - $0 - step) < 1e-6 }, "and does not break the roll")
    }

    /// A repeat and the time it was handed out.
    private struct Timed {
        let wokeAt: Double, at: Double, quadrant: Int, velocity: Int
    }

    /// Runs PressureRoll like LiveEngine does: inputs in time order, wake after each and at every nextWake.
    private static func simulate(_ steps: [Step], until end: Double) -> [Timed] {
        var roll = PressureRoll(origin: 0), out: [Timed] = [], i = 0, t = 0.0
        let events = steps.sorted { $0.t < $1.t }
        for _ in 0..<10_000 {
            let input = i < events.count ? events[i].t : .infinity
            let wake = roll.nextWake(after: t) ?? .infinity
            t = min(input, wake)
            if t > end { break }
            if input <= wake { events[i].apply(&roll); i += 1 }
            out += roll.wake(at: t).map { Timed(wokeAt: t, at: $0.at, quadrant: $0.quadrant, velocity: $0.velocity) }
        }
        return out
    }

    // MARK: LiveEngine (real time)

    /// No MIDI port: records what was sent and played; unschedule drops what is still in the future, as CoreMIDI's
    /// flush and the sampler do.
    private final class Recorder: LiveOutput {
        struct Event { let sentAt: Double, at: Double?, bytes: [UInt8] }
        private let lock = NSLock()
        private var events: [Event] = []
        private var played: [(track: Int, velocity: Int, at: Double?)] = []
        private(set) var unscheduled = 0

        func send(_ bytes: [UInt8], at: Double?) -> Bool {
            lock.withLock { events.append(Event(sentAt: LiveSnapshot.now(), at: at, bytes: bytes)) }
            return false
        }

        func play(track: Int, velocity: Int, at: Double?) { lock.withLock { played.append((track, velocity, at)) } }

        func unschedule() {
            let now = LiveSnapshot.now()
            lock.withLock {
                unscheduled += 1
                events.removeAll { ($0.at ?? 0) > now }
                played.removeAll { ($0.at ?? 0) > now }
            }
        }

        var sent: [Event] { lock.withLock { events } }
        var sounds: [(track: Int, velocity: Int, at: Double?)] { lock.withLock { played } }
    }

    private static func endToEnd(_ check: Check, _ catalog: ParamCatalog) {
        guard let ar4 = BuiltInPresets.rytm(catalog).first(where: { $0.id == "ar4" }) else { check.ok(false, "AR 4 exists"); return }
        check.ok(ar4.quadrants[snare].roll && !ar4.quadrants.enumerated().contains { $0.offset != snare && $0.element.roll },
                 "AR 4 rolls on D only")
        check.ok(PadMatch.usedSources(ar4).contains(.pressure), "WRITE TO PAD asks the pad for pressure")
        let rec = Recorder(), live = LiveEngine(preset: ar4, catalog: catalog, output: rec)
        let dCh = UInt8(ar4.quadrants[snare].channel - 1), cCh = UInt8(ar4.quadrants[2].channel - 1)
        let sd = UInt8(ar4.global.trackChannels[1] - 1), bd = UInt8(ar4.global.trackChannels[0] - 1)
        let start = LiveSnapshot.now()
        live.input([0x90 + dCh, 60, 100])                        // D: hit
        Thread.sleep(forTimeInterval: 0.04)
        for p: UInt8 in [40, 70, 90] { live.input([0xB0 + dCh, 20, p]); Thread.sleep(forTimeInterval: 0.02) }   // and press
        Thread.sleep(forTimeInterval: 0.3)
        live.input([0x90 + cCh, 60, 90])                         // C: a kick in between
        live.input([0x80 + cCh, 60, 0])
        Thread.sleep(forTimeInterval: 0.3)
        // lift inside the lookahead of the next repeat: it is already handed out and must be taken back
        let last = rec.sent.compactMap(\.at).max() ?? LiveSnapshot.now()
        Thread.sleep(forTimeInterval: max(0, last + step - AppConstants.Roll.lookaheadSeconds / 2 - LiveSnapshot.now()))
        let released = LiveSnapshot.now()
        live.input([0x80 + dCh, 60, 0])
        Thread.sleep(forTimeInterval: 0.3)
        let out = rec.sent, played = rec.sounds

        check.ok(out.first.map { $0.bytes == [0x90 + sd, 60, 100] && $0.at == nil && $0.sentAt - start < 0.005 } ?? false,
                 "the hit goes out first, at once: SD note 60 vel 100")
        let repeats = out.filter { $0.at != nil && $0.bytes.count == 3 && $0.bytes[0] == 0x90 + sd }
        let grid = repeats.compactMap(\.at), gaps = zip(grid, grid.dropFirst()).map { $1 - $0 }
        check.ok(repeats.count >= 5, "held pressure rolls through the engine (\(repeats.count) repeats)")
        check.ok(gaps.allSatisfy { abs($0 - step) < 1e-6 }, "repeats are timed exactly on the grid: \(gaps.map { Int($0 * 1000) }) ms")
        check.ok(repeats.filter { $0.sentAt <= ($0.at ?? 0) }.count >= repeats.count - 1,
                 "repeats are handed out ahead of their time (\(repeats.map { Int((($0.at ?? 0) - $0.sentAt) * 1000) }) ms)")
        check.ok(rec.unscheduled >= 1, "lifting inside the lookahead unschedules the pending repeat")
        check.ok(!out.contains { ($0.at ?? 0) > released && $0.bytes[0] == 0x90 + sd }, "no repeat sounds after the lift")
        check.ok(out.contains { $0.bytes == [0x80 + sd, 60, 0] && $0.sentAt >= released }, "the lift ends the note")
        check.ok(out.contains { $0.bytes[0] == 0x90 + bd }, "the kick on C plays during the roll")
        check.eq(played.count, out.filter { $0.bytes[0] & 0xF0 == 0x90 && $0.bytes[2] > 0 }.count,
                 "every undelivered hit and repeat plays on the Mac, at the same time")
        check.ok(played.first.map { $0.track == 1 && $0.velocity == 100 && $0.at == nil } ?? false,
                 "the Mac plays SD at once at the strike's velocity")
    }
}
