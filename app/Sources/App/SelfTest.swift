import Foundation

/// `AVO BOP --selftest <folder>`: the app's model, engine and both tabs, headless, with simulated strikes going in
/// through the engine's input (the path the pad's messages take) and the output recorded instead of sent. Checks
/// that a strike updates both tabs, plays exactly one initial hit, and that switching tabs during a roll neither
/// sends nor stops anything while a release from either tab ends it. Writes PNGs of both tabs. No MIDI is opened and
/// nothing is saved.
@MainActor
enum SelfTest {
    /// The engine's output: every message with the time it is due (a roll repeat's grid time, else now). It takes
    /// every message, so the Mac sound never plays; unscheduling drops what is still in the future, as CoreMIDI does.
    private final class Recorder: LiveOutput, @unchecked Sendable {
        private let lock = NSLock()
        private var items: [(at: Double, bytes: [UInt8])] = []

        func send(_ bytes: [UInt8], at: Double?) -> Bool {
            lock.withLock { items.append((at ?? LiveSnapshot.now(), bytes)) }
            return true
        }
        func play(track: Int, velocity: Int, at: Double?) {}
        func unschedule() {
            let now = LiveSnapshot.now()
            lock.withLock { items.removeAll { $0.at > now } }
        }
        func clear() { lock.withLock { items = [] } }
        var all: [(at: Double, bytes: [UInt8])] { lock.withLock { items } }
        func noteOns(since start: Double = 0, before end: Double = .infinity) -> Int {
            all.filter { $0.at >= start && $0.at < end && $0.bytes[0] & 0xF0 == 0x90 && $0.bytes.count > 2 && $0.bytes[2] > 0 }.count
        }
    }

    private static var failures = 0

    private static func check(_ ok: Bool, _ label: String) {
        print((ok ? "PASS " : "FAIL ") + label)
        if !ok { failures += 1 }
    }

    /// - Returns: the exit status (1 when any check failed)
    static func run(folder: String, catalog: ParamCatalog) -> Int32 {
        let recorder = Recorder()
        let model = AppModel(catalog: catalog, io: nil, output: recorder)
        let keepSelectOnHit = model.selectOnHit
        defer { model.selectOnHit = keepSelectOnHit }
        model.switchTo("ar4")   // AR 4 — Snare Roll; a saved file with its id would replace the built-in, so reset below
        let rytm = MappingConstants.rytmTracks
        guard let bd = model.preset.quadrants.firstIndex(where: { rytm[$0.instrument] == "BD" }),
              let sd = model.preset.quadrants.firstIndex(where: { rytm[$0.instrument] == "SD" }) else {
            print("FAIL the AR 4 kit has no BD and SD quadrant"); return 1
        }
        model.preset.tempo = AppConstants.Roll.bpm
        model.preset.quadrants[bd].roll = false
        model.preset.quadrants[sd].roll = true
        model.preset.quadrants[sd].rollThreshold = AppConstants.Roll.startPressure
        model.preset.quadrants[sd].rollHoldMs = Quadrant.defaultRollHoldMs
        let window = OffscreenWindow(model: model)
        let png = { (name: String) in _ = window.write((folder as NSString).appendingPathComponent(name)) }
        func wait(_ s: Double) { window.settle(s); model.refreshLive() }

        check(model.tab == .playing, "PLAYING is the tab the app opens on")
        wait(0.2)

        // idle tab switching sends nothing
        recorder.clear()
        for _ in 0..<20 { model.tab = model.tab == .playing ? .trigger : .playing; wait(0.01) }
        wait(0.1)
        check(recorder.all.isEmpty, "20 tab switches while idle send no MIDI")

        // a strike, from each tab: one note-on, both tabs' snapshot updated
        model.selectOnHit = true
        model.select(sd)
        for tab in AppTab.allCases {
            model.tab = tab
            wait(0.05)
            recorder.clear()
            let before = model.live.strikeCount[bd]
            model.play(.tap(velocity: 101), on: bd)
            wait(0.06)
            png("\(tab.rawValue.lowercased())-strike.png")
            wait(0.3)
            check(recorder.noteOns() == 1, "\(tab.rawValue): a tap on \(rytm[model.preset.quadrants[bd].instrument]) sends exactly one note-on (got \(recorder.noteOns()))")
            check(model.live.strikeCount[bd] == before + 1 && model.live.strikeVelocity[bd] == 101,
                  "\(tab.rawValue): the strike shows velocity 101 in the shared live state")
            check(model.selected == bd, "\(tab.rawValue): Select on hit selected the struck quadrant")
        }

        // a hard tap on the rolling snare stays one hit
        recorder.clear()
        model.play(.tap(velocity: 120), on: sd)
        wait(0.4)
        check(recorder.noteOns() == 1 && model.live.rollRepeats[sd] == 0, "a hard tap on the roll snare is one hit, no roll")

        // a deliberate hold rolls; tab switches mid-roll change nothing; the release (on the other tab) ends it
        for (start, end) in [(AppTab.playing, AppTab.trigger), (AppTab.trigger, AppTab.playing)] {
            model.tab = start
            wait(0.05)
            recorder.clear()
            let t0 = LiveSnapshot.now(), strikes = model.live.strikeCount[sd]
            model.play(.hold(velocity: 90, pressure: 0.85), on: sd)
            wait(0.55)
            check(model.live.rolling[sd], "\(start.rawValue): a hold past the threshold rolls")
            check(recorder.noteOns(since: t0, before: t0 + AppConstants.Roll.armSeconds - 0.01) == 1,
                  "\(start.rawValue): only the strike sounds before the hold time")
            png("\(start.rawValue.lowercased())-roll.png")
            // switch tabs while the pad is still held; judge only samples taken before the scripted release
            let beforeSwitch = recorder.noteOns(), releaseAt = t0 + AppConstants.Timing.holdSeconds - 0.03
            var samples: [Bool] = []
            for i in 0..<11 {
                model.tab = i == 10 ? end : (model.tab == .playing ? .trigger : .playing)
                wait(0.03)
                if LiveSnapshot.now() < releaseAt { samples.append(model.live.rolling[sd]) }
            }
            let during = recorder.noteOns(before: releaseAt) - beforeSwitch
            check(samples.count >= 5 && samples.allSatisfy { $0 } && during >= 2,
                  "\(start.rawValue)→\(end.rawValue): the roll keeps repeating through 11 tab switches " +
                  "(rolling at \(samples.filter { $0 }.count)/\(samples.count) samples, \(during) repeats during them)")
            png("\(end.rawValue.lowercased())-held.png")
            wait(max(0, t0 + AppConstants.Timing.holdSeconds + 0.2 - LiveSnapshot.now()))
            let atRelease = recorder.noteOns()
            check(!model.live.rolling[sd] && !model.live.held[sd], "release on \(end.rawValue) stops the roll")
            wait(0.4)
            check(recorder.noteOns() == atRelease, "nothing sounds after the release")
            let last = recorder.all.last { $0.bytes[0] & 0xF0 == 0x80 || $0.bytes[0] & 0xF0 == 0x90 }
            check(last.map { $0.bytes[0] & 0xF0 == 0x80 } ?? false, "the last note message is the note-off")
            check(model.live.strikeCount[sd] == strikes + 1, "the hold counts as one strike (got \(model.live.strikeCount[sd] - strikes))")
            print("     \(start.rawValue)→\(end.rawValue): 1 strike + \(model.live.rollRepeats[sd]) roll repeats")
        }
        print(failures == 0 ? "selftest: ALL PASS" : "selftest: \(failures) FAIL")
        return failures == 0 ? 0 : 1
    }
}
