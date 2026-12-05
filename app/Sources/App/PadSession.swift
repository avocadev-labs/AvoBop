import Foundation

/// A headless conversation with the real pad for the command-line tools (`--probe`, `--native`): read all presets,
/// write live edits to the edit buffer, keep copies on disk. Runs the current run loop while it waits.
final class PadSession {
    let io = MidiIO(rule: .automatic(.rytm))
    private let lock = NSLock()
    private var pad = PadState()

    init() {
        io.onSysex = { [weak self] bytes in self?.lock.withLock { _ = self?.pad.receive(bytes) } }
    }

    /// Asks for the identity and the five presets and waits for them.
    /// - Returns: what arrived (check `editBuffer` / `slots`)
    func read() -> PadState {
        lock.withLock { pad.requested() }
        io.sendToPad(PadSysex.identityRequest)
        io.sendToPad(PadSysex.requestPresets())
        let deadline = Date().addingTimeInterval(AppConstants.Timing.probeTimeoutSeconds)
        while Date() < deadline && lock.withLock({ pad.isReading || pad.firmware == nil }) { PadSession.wait(0.05) }
        return lock.withLock { pad }
    }

    /// Live edits that turn the edit buffer `from` into `to` (never a stored slot), one field per message.
    /// - Returns: how many fields were sent, nil when the pad is not connected
    func writeEditBuffer(from: [Int], to: [Int]) -> Int? {
        let changes = PadFields.diff(from, to)
        for c in changes {
            guard io.sendToPad(PadSysex.editMessage(index: c.index, value: c.value)) else { return nil }
            PadSession.wait(AppConstants.Pad.editGapSeconds)
        }
        return changes.count
    }

    static func wait(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
}

/// Copies of pad presets on disk (`~/Documents/AVO BOP/Backups`), as `{"slot": n, "fields": [...]}`.
enum PadBackup {
    /// Writes one preset's fields.
    /// - Parameters:
    ///   - fields: 448 fields
    ///   - slot: 0 = edit buffer, 1–4 = stored slot
    ///   - url: the file
    static func save(_ fields: [Int], slot: Int, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let json = JSON.object([("slot", .number(Double(slot))), ("fields", .array(fields.map { .number(Double($0)) }))])
        try Data(json.serialized().utf8).write(to: url)
    }

    /// Reads a file written by `save`.
    static func load(_ url: URL) throws -> [Int] {
        let json = try JSON.parse(Data(contentsOf: url))
        guard let items = json["fields"]?.array, items.count == PadSysex.fieldCount else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path])
        }
        return items.map { Int($0.number ?? 0) }
    }

    /// The edit buffer and slots 1–4 in a new `native-<time>` folder; it becomes the restore point unless the edit
    /// buffer already is a Native profile (restore goes back to the user's own preset).
    /// - Returns: the folder
    static func saveAll(edit: [Int], slots: [[Int]]) throws -> URL {
        let folder = AppConstants.backupsFolder.appendingPathComponent("native-\(stamp())", isDirectory: true)
        try save(edit, slot: 0, to: folder.appendingPathComponent("edit.json"))
        for (i, slot) in slots.enumerated() { try save(slot, slot: i + 1, to: folder.appendingPathComponent("slot\(i + 1).json")) }
        if !NativeProfile.isApplied(edit) { try folder.path.write(to: latestFile, atomically: true, encoding: .utf8) }
        return folder
    }

    /// The newest backup that holds the user's own edit buffer.
    static func latest() -> URL? {
        (try? String(contentsOf: latestFile, encoding: .utf8)).map { URL(fileURLWithPath: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    private static var latestFile: URL { AppConstants.backupsFolder.appendingPathComponent("native-latest.txt") }

    /// A file-name-safe timestamp.
    static func stamp() -> String {
        ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
    }
}
