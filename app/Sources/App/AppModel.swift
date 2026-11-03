import Combine
import Foundation

/// The app's state for the window: the preset being edited, the mapping rows, the live view, the pad and the ports.
/// Edits go straight to the engine (held notes keep sounding); SAVE writes the preset file.
@MainActor
final class AppModel: ObservableObject {
    let catalog: ParamCatalog
    let list: MappingList
    let store: PresetStore

    @Published var preset: Preset { didSet { presetChanged(from: oldValue) } }
    @Published private(set) var dirty = false
    @Published private(set) var midi = MidiStatus()
    @Published private(set) var pad = PadState()
    @Published private(set) var live = LiveSnapshot()
    @Published private(set) var message = ""
    @Published private(set) var presetFiles: [URL] = []
    @Published private(set) var currentFile: URL?
    @Published var editing: RowID?

    private let io: MidiIO?
    private let engine: LiveEngine
    private var timers: [Timer] = []
    private var following = false
    private var writePending = false

    /// - Parameters:
    ///   - catalog: parameter databases
    ///   - io: CoreMIDI, nil for the snapshot demo (no ports opened)
    init(catalog: ParamCatalog, io: MidiIO?) {
        self.catalog = catalog
        self.io = io
        list = MappingList(catalog: catalog)
        store = PresetStore(catalog: catalog, folder: AppConstants.presetsFolder)
        let (start, file, note) = AppModel.startingPreset(store)
        preset = start
        currentFile = file
        message = note
        engine = LiveEngine(preset: start, catalog: catalog) { bytes in io?.send(bytes) ?? false }
        presetFiles = store.files()
        guard let io else { return }
        io.onChannelMessage = { [engine] bytes in engine.input(bytes) }
        io.onSysex = { [weak self] bytes in Task { @MainActor in self?.padSysex(bytes) } }
        io.onStatus = { [weak self] status in Task { @MainActor in self?.statusChanged(status) } }
        statusChanged(io.status)
        startTimers(io)
    }

    var rows: [MappingRow] { list.rows(preset) }

    // MARK: start-up

    private static func startingPreset(_ store: PresetStore) -> (Preset, URL?, String) {
        if let path = UserDefaults.standard.string(forKey: AppConstants.DefaultsKey.lastPreset) {
            let url = URL(fileURLWithPath: path)
            if let res = try? store.load(url), res.ok {
                return (res.preset, url, "Loaded \(url.lastPathComponent)" + AppModel.errorNote(res.errors))
            }
        }
        return (PresetStore.firstLaunchPreset(store.catalog), nil, "New mapping from the pad's current notes (A CP, B SD, C BD, D BT)")
    }

    private static func errorNote(_ errors: [String]) -> String {
        errors.isEmpty ? "" : " — \(errors.count) field(s) reset: \(errors[0])"
    }

    private func startTimers(_ io: MidiIO) {
        let refresh = Timer(timeInterval: 1 / AppConstants.Timing.refreshHz, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshLive() }
        }
        let rescan = Timer(timeInterval: AppConstants.Timing.rescanSeconds, repeats: true) { _ in io.rescan() }
        for t in [refresh, rescan] { RunLoop.main.add(t, forMode: .common) }
        timers = [refresh, rescan]
    }

    private func refreshLive() {
        let next = engine.read()
        var a = next, b = live
        a.time = 0; b.time = 0
        if a != b || live.isAnimating || next.isAnimating { live = next }
    }

    // MARK: preset edits

    private func presetChanged(from old: Preset) {
        guard preset != old else { return }
        engine.update(preset)
        if !following { dirty = true }
    }

    /// Adds a mapping row (to the quadrant of the row being edited, else A) and opens its editor.
    func addMapping() {
        guard let (p, id) = list.add(preset, preferred: editing?.quadrant ?? 0) else {
            say("All 16 modulation slots are in use (4 per quadrant)")
            return
        }
        preset = p
        editing = id
    }

    /// Removes a modulation row.
    func remove(_ row: RowID) {
        preset = list.remove(preset, row)
        if editing == row { editing = nil }
    }

    /// Moves a modulation row to another quadrant, keeping its editor open.
    func move(_ row: RowID, to q: Int) {
        let (p, id) = list.move(preset, row, to: q)
        if id == row && q != row.quadrant { say("Quadrant \(MappingConstants.quadrantLetters[q]) has no free slot") }
        preset = p
        if editing == row { editing = id }
    }

    // MARK: files

    /// Loads a preset file: sounding notes end, the input side follows the pad when its edit buffer is known.
    func load(_ url: URL) {
        do {
            let res = try store.load(url)
            guard res.ok else { say("\(url.lastPathComponent): \(res.errors.first ?? "not a preset")"); return }
            engine.load(res.preset)
            following = true
            preset = res.preset
            if let fields = pad.editBuffer { preset = PadMatch.follow(fields, preset) }
            following = false
            dirty = false
            currentFile = url
            editing = nil
            UserDefaults.standard.set(url.path, forKey: AppConstants.DefaultsKey.lastPreset)
            say("Loaded \(url.lastPathComponent)" + AppModel.errorNote(res.errors))
        } catch {
            say("Could not read \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    /// Writes the preset to `<name>.avobop.json` in the presets folder.
    func save() {
        do {
            let url = try store.save(preset)
            currentFile = url
            dirty = false
            presetFiles = store.files()
            UserDefaults.standard.set(url.path, forKey: AppConstants.DefaultsKey.lastPreset)
            say("Saved \(url.lastPathComponent)")
        } catch {
            say("Could not save: \(error.localizedDescription)")
        }
    }

    func reloadFileList() { presetFiles = store.files() }

    // MARK: ports

    /// Picks the output by name; nil = the first port whose name contains "Rytm".
    func chooseOutput(_ name: String?) {
        UserDefaults.standard.set(name, forKey: AppConstants.DefaultsKey.output)
        io?.chooseOutput(name)
    }

    var chosenOutput: String? { UserDefaults.standard.string(forKey: AppConstants.DefaultsKey.output) }

    private func statusChanged(_ status: MidiStatus) {
        let padAppeared = status.padConnected && !midi.padConnected
        midi = status
        if padAppeared { readPad() }
    }

    // MARK: the pad

    /// Asks the pad for its presets (edit buffer + slots 1–4).
    func readPad() {
        guard let io, io.sendToPad(PadSysex.requestPresets()) else { say("BopPad not connected"); return }
        pad.requested()
        _ = io.sendToPad(PadSysex.identityRequest)
    }

    /// WRITE TO PAD: live edits to the pad's edit buffer so it sends what the rows expect (heard at once, not
    /// stored in a slot), then reads it back.
    func writeToPad() {
        guard let io, midi.padConnected else { say("BopPad not connected"); return }
        guard let fields = pad.editBuffer else {
            writePending = true
            readPad()
            say("Reading the pad first…")
            return
        }
        let changes = PadFields.diff(fields, PadMatch.fieldsToWrite(fields, preset))
        preset.global.input = PadMatch.inputToWrite(preset)
        guard !changes.isEmpty else { say("The pad already sends what the rows expect"); return }
        for c in changes { _ = io.sendToPad(PadSysex.editMessage(index: c.index, value: c.value)) }
        pad.apply(changes)
        say("Wrote \(changes.count) field(s) to the pad's edit buffer (not stored in a slot); reading back…")
        readPad()
    }

    private func padSysex(_ bytes: [UInt8]) {
        guard let index = pad.receive(bytes) else { return }
        if index == 0, let fields = pad.editBuffer {
            following = true
            preset = PadMatch.follow(fields, preset)
            following = false
        }
        guard !pad.isReading else { return }
        if writePending { writePending = false; writeToPad(); return }
        say("Read the BopPad\(pad.firmware.map { " (firmware \($0))" } ?? ""): " +
            (pad.editBuffer.map { PadState.summary($0).map { $0.components(separatedBy: "  modline1")[0] }.joined(separator: " · ") } ?? ""))
    }

    // MARK: messages and the snapshot demo

    private func say(_ text: String) { message = text }

    /// Sets what the snapshot shows (no MIDI in snapshot mode).
    func showDemo(status: MidiStatus, live demo: LiveSnapshot, message text: String) {
        midi = status
        live = demo
        message = text
    }
}
