import Foundation

/// `AVO BOP --native <command>`: the Native Expression Profile on the real pad (D18). Every write goes to the edit
/// buffer only, after a full backup; stored slots 1–4 are never written.
///   backup                      copy the edit buffer and slots 1–4 to Backups/native-<time>/
///   apply [pressure|radius|initialRadius|relativeRadius]   back up, then load the profile (modline 6 Pitch Bend source)
///   restore [<backup folder>]   put the backed-up edit buffer back (default: the latest native backup)
///   capture <seconds> <file.tsv>   log every channel message with its CoreMIDI arrival time
///   replay <file.tsv>           run a capture through the expression input and print each touch's gestures
enum NativeTool {
    static func run(_ args: [String]) -> Int32 {
        let command = args.first ?? ""
        if command == "replay", args.count > 1 { return replay(URL(fileURLWithPath: args[1])) }
        let session = PadSession()
        guard session.io.status.padConnected else { print("FAIL the BopPad is not connected"); return 1 }
        switch command {
        case "backup": return backup(session) == nil ? 1 : 0
        case "apply": return apply(session, source: args.count > 1 ? ModSource(rawValue: args[1]) : .pressure)
        case "restore": return restore(session, folder: args.count > 1 ? URL(fileURLWithPath: args[1]) : latestBackup())
        case "capture":
            guard args.count > 2, let seconds = Double(args[1]) else { break }
            return capture(session, seconds: seconds, to: URL(fileURLWithPath: args[2]))
        default: break
        }
        print("usage: --native backup | apply [source] | restore [folder] | capture <seconds> <file.tsv> | replay <file.tsv>")
        return 2
    }

    // MARK: commands

    /// Reads all five presets and writes them to a new folder.
    /// - Returns: the folder and the edit buffer, nil when the pad did not answer or the files could not be written
    private static func backup(_ session: PadSession) -> (folder: URL, edit: [Int])? {
        let pad = session.read()
        guard let edit = pad.editBuffer, pad.slots.allSatisfy({ $0 != nil }) else {
            print("FAIL the pad did not send all five presets")
            return nil
        }
        let folder = AppConstants.backupsFolder.appendingPathComponent("native-\(PadBackup.stamp())", isDirectory: true)
        do {
            try PadBackup.save(edit, slot: 0, to: folder.appendingPathComponent("edit.json"))
            for (i, slot) in pad.slots.enumerated() {
                if let slot { try PadBackup.save(slot, slot: i + 1, to: folder.appendingPathComponent("slot\(i + 1).json")) }
            }
            // restore goes back to the user's own edit buffer, never to an earlier Native profile
            if !NativeProfile.isApplied(edit) { try folder.path.write(to: latestFile, atomically: true, encoding: .utf8) }
        } catch {
            print("FAIL backup: \(error.localizedDescription)")
            return nil
        }
        print("Backed up edit buffer \"\(PadFields.name(edit))\" + slots 1-4 (firmware \(pad.firmware ?? "?")) to \(folder.path)")
        return (folder, edit)
    }

    private static func apply(_ session: PadSession, source: ModSource?) -> Int32 {
        guard let source, NativeProfile.pitchBendSources.contains(source) else {
            print("FAIL Pitch Bend source must be one of \(NativeProfile.pitchBendSources.map(\.rawValue).joined(separator: ", "))")
            return 2
        }
        guard let saved = backup(session) else { return 1 }
        if NativeProfile.isApplied(saved.edit) { print("Note: the edit buffer already holds a Native profile") }
        let target = NativeProfile.fields(saved.edit, pitchBend: source)
        return write(session, from: saved.edit, to: target, what: "Native profile (Pitch Bend = \(source.rawValue))")
    }

    private static func restore(_ session: PadSession, folder: URL?) -> Int32 {
        guard let folder else { print("FAIL no native backup found; pass a folder"); return 2 }
        let original: [Int]
        do { original = try PadBackup.load(folder.appendingPathComponent("edit.json")) } catch {
            print("FAIL \(error.localizedDescription)")
            return 1
        }
        guard let current = session.read().editBuffer else { print("FAIL the pad did not send its edit buffer"); return 1 }
        return write(session, from: current, to: original, what: "edit buffer from \(folder.lastPathComponent)")
    }

    /// Live edits, then a read-back that must equal the target.
    private static func write(_ session: PadSession, from: [Int], to target: [Int], what: String) -> Int32 {
        guard let sent = session.writeEditBuffer(from: from, to: target) else { print("FAIL the pad went away"); return 1 }
        guard let back = session.read().editBuffer else { print("FAIL no read-back"); return 1 }
        let left = PadFields.diff(back, target)
        guard left.isEmpty else {
            print("FAIL wrote \(sent) field(s); \(left.count) differ on read-back: " +
                  left.prefix(8).map { "\($0.index)=\(back[$0.index])≠\($0.value)" }.joined(separator: " "))
            return 1
        }
        print("Loaded \(what) into the edit buffer: \(sent) field(s), read-back OK (no slot stored)")
        for line in PadState.summary(back) { print("  " + line) }
        return 0
    }

    /// Logs `arrival_ns<TAB>hex bytes` per message until the time is up. Arrival = the packet's CoreMIDI host time.
    private static func capture(_ session: PadSession, seconds: Double, to url: URL) -> Int32 {
        let lock = NSLock()
        var lines: [String] = []
        lines.reserveCapacity(200_000)
        session.io.onTimedChannelMessage = { bytes, host in
            let line = "\(HostClock.nanoseconds(host))\t" + bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
            lock.withLock { lines.append(line) }
        }
        print("Capturing \(Int(seconds)) s — play the pad now")
        let end = Date().addingTimeInterval(seconds)
        var shown = 0
        while Date() < end {
            PadSession.wait(1)
            let count = lock.withLock { lines.count }
            print("  \(Int(end.timeIntervalSinceNow.rounded())) s left, \(count) messages (+\(count - shown))")
            shown = count
        }
        session.io.onTimedChannelMessage = nil
        let text = lock.withLock { lines }.joined(separator: "\n") + "\n"
        do { try text.write(to: url, atomically: true, encoding: .utf8) } catch {
            print("FAIL \(error.localizedDescription)")
            return 1
        }
        print("Wrote \(shown) messages to \(url.path)")
        return 0
    }

    /// Prints every touch of a capture with what the gesture detector saw, then counts per quadrant.
    private static func replay(_ url: URL) -> Int32 {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { print("FAIL cannot read \(url.path)"); return 1 }
        let touches = CaptureReplay.touches(text, settings: ExpressionInput().settings)
        guard let t0 = touches.first?.start else { print("No touches"); return 1 }
        let f = { (x: Double) in String(format: "%.2f", x) }
        for t in touches {
            let names = GestureKind.allCases.filter { t.gestures.contains($0) }.map(\.rawValue).joined(separator: " ")
            print("\(f(t.start - t0))s \(MappingConstants.quadrantLetters[t.quadrant]) \(Int((t.end - t.start) * 1000))ms " +
                  "vel \(f(t.velocity)) pmax \(f(t.peakPressure)) dr \(f(t.maxDisplacement)) rel \(f(t.releaseSpeed))  \(names)")
        }
        for (q, c) in CaptureReplay.counts(touches).enumerated() {
            print("\(MappingConstants.quadrantLetters[q]): " + GestureKind.allCases.map { "\($0.rawValue) \(c[$0] ?? 0)" }.joined(separator: " · "))
        }
        return 0
    }

    // MARK: latest backup

    private static var latestFile: URL { AppConstants.backupsFolder.appendingPathComponent("native-latest.txt") }

    private static func latestBackup() -> URL? {
        (try? String(contentsOf: latestFile, encoding: .utf8)).map { URL(fileURLWithPath: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
}
