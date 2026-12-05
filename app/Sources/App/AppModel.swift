import Combine
import Foundation

/// The two main tabs (user request 2026-11-24): set up each quadrant's response, or play. Both read the one engine.
enum AppTab: String, CaseIterable {
    case trigger = "TRIGGER", playing = "PLAYING", expression = "EXPRESSION", sound = "SOUND"
}

/// The app's state for the window: the active software preset, the mapping rows, the live view, the pad and the
/// ports. Edits go straight to the engine (held notes keep sounding); SAVE writes the preset file. Switching presets
/// keeps unsaved edits for the session, so switching back finds them.
@MainActor
final class AppModel: ObservableObject {
    let catalog: ParamCatalog
    let list: MappingList
    let store: PresetStore
    let library: PresetLibrary
    /// SOUND tab (D20): did each strike come back as sound on an audio input?
    let sound: SoundDetector

    @Published var preset: Preset { didSet { presetChanged(from: oldValue) } }
    @Published private(set) var dirty = false
    @Published private(set) var midi = MidiStatus()
    @Published private(set) var pad = PadState()
    @Published private(set) var live = LiveSnapshot()
    @Published private(set) var message = ""
    @Published private(set) var entries: [PresetEntry] = []
    @Published private(set) var activeId = ""
    @Published var tab = AppTab.playing
    /// The quadrant TRIGGER edits (UI only, never saved, never affects playing).
    @Published var selected = 0
    /// TRIGGER: striking a quadrant on the pad selects it.
    @Published var selectOnHit = UserDefaults.standard.bool(forKey: AppConstants.DefaultsKey.selectOnHit) {
        didSet { UserDefaults.standard.set(selectOnHit, forKey: AppConstants.DefaultsKey.selectOnHit) }
    }
    @Published var editing: RowID?
    /// EXPRESSION tab (D19): the lab's live view, the quadrant it shows and every quadrant's calibration.
    @Published private(set) var lab = LabSnapshot()
    @Published var labQuadrant = 0
    @Published var expression = Array(repeating: ExpressionInput.QuadrantSettings(), count: 4) {
        didSet { engine.configureExpression(expression) }
    }
    /// The pad slot a SWITCH asked for, until a read-back confirms it.
    @Published private(set) var slotRequest: Int?

    private let io: MidiIO?
    private let link: DeviceLink?
    private let engine: LiveEngine
    private var timers: [Timer] = []
    private var following = false
    private var writePending = false
    private var sessionEdits: [String: Preset] = [:]
    private var lastAudition = -Double.infinity

    /// - Parameters:
    ///   - catalog: parameter databases
    ///   - io: CoreMIDI, nil for the snapshot demo (no ports opened)
    ///   - link: the Max device's link, nil when the AVO BOP Link helper serves it (or in the snapshot demo)
    ///   - output: without `io`, where the engine's output goes (the self-test records it); nil = silent
    init(catalog: ParamCatalog, io: MidiIO?, link: DeviceLink? = nil, output: LiveOutput? = nil) {
        self.catalog = catalog
        self.io = io
        self.link = link
        list = MappingList(catalog: catalog)
        store = PresetStore(catalog: catalog, folder: AppConstants.presetsFolder)
        library = PresetLibrary(store: store)
        let all = library.entries()
        let start = AppModel.startingEntry(all)
        preset = start.preset
        entries = all
        activeId = start.id
        selected = start.preset.selected
        message = "Active preset: \(start.name)"
        sound = SoundDetector(autostart: io != nil)
        guard let io else {   // the snapshot demo and the self-test: no ports, no sound
            engine = LiveEngine(preset: start.preset, catalog: catalog, output: output ?? SilentOutput())
            return
        }
        let sampler = DrumSampler()
        if !sampler.problem.isEmpty { message = sampler.problem }
        engine = LiveEngine(preset: start.preset, catalog: catalog, output: MidiAndMacOutput(io: io, sampler: sampler))
        // the only place the pad's input is wired: set once here, never by a view, so tabs cannot add listeners
        io.onTimedChannelMessage = { [engine] bytes, host in engine.input(bytes, arrival: HostClock.uptime(host)) }
        io.onSysex = { [weak self] bytes in
            link?.fromPad(bytes)
            Task { @MainActor in self?.padSysex(bytes) }
        }
        io.onStatus = { [weak self] status in Task { @MainActor in self?.statusChanged(status) } }
        io.setOutput(outputRule)
        statusChanged(io.status)
        startTimers(io)
    }

    /// The mapping rows in the performer's quadrant order (C, D, A, B), each quadrant's trigger first.
    var rows: [MappingRow] {
        let rank = { (q: Int) in MappingConstants.performanceOrder.firstIndex(of: q) ?? q }
        return list.rows(preset).enumerated().sorted { (rank($0.element.quadrant), $0.offset) < (rank($1.element.quadrant), $1.offset) }
            .map(\.element)
    }
    var target: TargetInfo { TargetInfo.of(preset.target, catalog) }
    var activeEntry: PresetEntry? { entries.first { $0.id == activeId } }

    /// The pad's slot as the tab bar shows it: the stored slot its edit buffer equals, or why that is not known.
    var padSlotText: String {
        guard midi.padConnected else { return "—" }
        if let pending = slotRequest { return "\(pending)…" }
        guard pad.editBuffer != nil else { return "?" }
        return pad.matchingSlot.map(String.init) ?? "edited"
    }

    /// Presets of one device, built-ins first.
    func entries(for target: TargetID) -> [PresetEntry] { entries.filter { $0.target == target } }

    /// True when a preset has edits not saved yet (the active one, or one switched away from).
    func isEdited(_ id: String) -> Bool { id == activeId ? dirty : sessionEdits[id] != nil }

    // MARK: start-up

    private static func startingEntry(_ all: [PresetEntry]) -> PresetEntry {
        let defaults = UserDefaults.standard
        if let id = defaults.string(forKey: AppConstants.DefaultsKey.lastPresetId), let e = all.first(where: { $0.id == id }) { return e }
        if let path = defaults.string(forKey: AppConstants.DefaultsKey.lastPreset),
           let e = all.first(where: { $0.url?.path == path }) { return e }
        return all[0]   // AR 1
    }

    private func startTimers(_ io: MidiIO) {
        let refresh = Timer(timeInterval: 1 / AppConstants.Timing.refreshHz, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshLive() }
        }
        let rescan = Timer(timeInterval: AppConstants.Timing.rescanSeconds, repeats: true) { _ in io.rescan() }
        for t in [refresh, rescan] { RunLoop.main.add(t, forMode: .common) }
        timers = [refresh, rescan]
    }

    /// Reads the engine's snapshot into `live` (both tabs draw from it). Internal so the self-test can pump it.
    func refreshLive() {
        let next = engine.read()
        var a = next, b = live
        a.time = 0; b.time = 0
        if selectOnHit, let q = (0..<4).max(by: { next.strikeAt[$0] < next.strikeAt[$1] }),
           next.strikeCount[q] != live.strikeCount[q] { selected = q }
        if a != b || live.isAnimating || next.isAnimating { live = next }
        if tab == .expression { lab = engine.readLab() }
        sound.refresh(next)
    }

    /// RESET RANGE in the lab: min/max of the shown quadrant start again.
    func resetLabRanges() { engine.resetLabRanges(labQuadrant) }

    // MARK: preset edits

    private func presetChanged(from old: Preset) {
        guard preset != old else { return }
        engine.update(preset)
        if preset.destination != old.destination || preset.target != old.target { io?.setOutput(outputRule) }
        if !following {
            dirty = true
            if tab == .trigger && soundChanged(old, selected) { audition(selected) }
        }
    }

    /// True when an edit changed what the quadrant plays (not only how it responds).
    private func soundChanged(_ old: Preset, _ q: Int) -> Bool {
        let a = old.quadrants[q], b = preset.quadrants[q], routing = list.routing
        let before = routing.triggerTarget(old, q), after = routing.triggerTarget(preset, q)
        return a.instrument != b.instrument || a.action != b.action || before.channel != after.channel || before.note != after.note
    }

    // MARK: playing from the app

    /// Plays a gesture on a quadrant through the engine, exactly as if the pad had sent it.
    func play(_ gesture: Gesture, on q: Int) {
        for m in GestureScript.messages(gesture, preset: preset, quadrant: q) { engine.input(m.bytes, after: m.delay) }
    }

    /// One short hit of the quadrant's sound, so an edit is heard (at most every `auditionGapSeconds`).
    func audition(_ q: Int) {
        let now = LiveSnapshot.now()
        guard now - lastAudition >= AppConstants.Timing.auditionGapSeconds else { return }
        lastAudition = now
        play(.tap(velocity: AppConstants.Audition.velocity), on: q)
    }

    /// Selects the quadrant TRIGGER edits.
    func select(_ q: Int) {
        guard (0..<4).contains(q) else { return }
        selected = q
        closeEditor()
    }

    /// Adds a mapping row (to the selected quadrant when it has a free slot) and opens its editor; the selection
    /// follows the row, since TRIGGER lists the selected quadrant's rows.
    func addMapping() {
        guard let (p, id) = list.add(preset, preferred: selected) else {
            say("All 16 modulation slots are in use (4 per quadrant)")
            return
        }
        preset = p
        selected = id.quadrant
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
        if editing == row { editing = id; selected = id.quadrant }
    }

    /// Closes the open mapping-row editor.
    func closeEditor() { editing = nil }

    // MARK: software presets

    /// SWITCH: makes a preset the active one at once (software routing only). Unsaved edits of the preset being
    /// left stay for the session. A preset with a hardware slot also selects that slot on the pad by Program Change,
    /// which never changes what the slots hold.
    func switchTo(_ id: String) {
        guard id != activeId, let entry = entries.first(where: { $0.id == id }) else { return }
        if dirty { sessionEdits[activeId] = preset }
        let edited = sessionEdits.removeValue(forKey: id)
        activate(edited ?? entry.preset, id: id, dirty: edited != nil)
        say("Switched to \(entry.name)" + (edited != nil ? " (unsaved edits kept)" : ""))
        if entry.preset.hardwareSlot > 0 { selectPadSlot(entry.preset.hardwareSlot) }
    }

    /// LOAD: reads a preset file from disk again (discarding unsaved edits of that preset) and activates it.
    func load(_ url: URL) {
        do {
            let res = try store.load(url)
            guard res.ok else { say("\(url.lastPathComponent): \(res.errors.first ?? "not a preset")"); return }
            let id = PresetLibrary.entryId(res.preset, url)
            sessionEdits[id] = nil
            if dirty && id != activeId { sessionEdits[activeId] = preset }
            activate(res.preset, id: id, dirty: false)
            say("Loaded \(url.lastPathComponent)" + AppModel.errorNote(res.errors))
        } catch {
            say("Could not read \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    private func activate(_ next: Preset, id: String, dirty isDirty: Bool) {
        engine.load(next)
        following = true
        preset = next
        if let fields = pad.editBuffer { preset = PadMatch.follow(fields, preset) }
        following = false
        dirty = isDirty
        activeId = id
        closeEditor()
        guard let io else { return }   // the snapshot demo leaves the user's defaults alone
        io.setOutput(outputRule)
        UserDefaults.standard.set(id, forKey: AppConstants.DefaultsKey.lastPresetId)
    }

    /// SAVE: writes the active preset to `<name>.avobop.json` (a built-in saved this way overrides the built-in).
    func save() {
        do {
            if preset.id.isEmpty { preset.id = UUID().uuidString }
            let url = try store.save(preset)
            dirty = false
            sessionEdits[activeId] = nil
            activeId = PresetLibrary.entryId(preset, url)
            reloadLibrary()
            UserDefaults.standard.set(activeId, forKey: AppConstants.DefaultsKey.lastPresetId)
            say("Saved \(url.lastPathComponent)")
        } catch {
            say("Could not save: \(error.localizedDescription)")
        }
    }

    /// IMPORT: copies a preset file into the library under a free name and switches to it.
    func importPreset(_ url: URL) {
        do {
            let (imported, file) = try library.importFile(url)
            reloadLibrary()
            switchTo(PresetLibrary.entryId(imported, file))
            say("Imported \(url.lastPathComponent) as \(file.lastPathComponent)")
        } catch {
            say("Could not import \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    /// EXPORT: writes the active preset (with unsaved edits) to a chosen file.
    func exportPreset(to url: URL) {
        do {
            try library.export(preset, to: url)
            say("Exported \(preset.name) to \(url.lastPathComponent)")
        } catch {
            say("Could not export: \(error.localizedDescription)")
        }
    }

    func reloadLibrary() { entries = library.entries() }

    private static func errorNote(_ errors: [String]) -> String {
        errors.isEmpty ? "" : " — \(errors.count) field(s) reset: \(errors[0])"
    }

    // MARK: ports

    /// How the active preset finds its output: its own destination, else automatic for its device.
    var outputRule: OutputRule { preset.destination.isEmpty ? .automatic(preset.target) : .named(preset.destination) }

    /// Sets the active preset's destination (nil = automatic). SAVE makes the preset remember it.
    func chooseOutput(_ name: String?) {
        preset.destination = name ?? ""
        io?.setOutput(outputRule)
    }

    private func statusChanged(_ status: MidiStatus) {
        let padAppeared = status.padConnected && !midi.padConnected
        midi = status
        link?.update(padConnected: status.padConnected, padPort: status.padPort)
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

    /// LOAD NATIVE (D18): backs up the edit buffer and slots 1–4, then live-edits the Native Expression Profile into
    /// the edit buffer (never a stored slot) and reads back. Needs a full read first.
    func loadNativeProfile() {
        guard let io, midi.padConnected else { say("BopPad not connected"); return }
        guard let edit = pad.editBuffer, pad.slots.allSatisfy({ $0 != nil }) else {
            readPad()
            say("Reading the pad first: press LOAD NATIVE again when it is read")
            return
        }
        let folder: URL
        do { folder = try PadBackup.saveAll(edit: edit, slots: pad.slots.compactMap { $0 }) } catch {
            say("Native profile not loaded: backup failed (\(error.localizedDescription))")
            return
        }
        sendEdits(io, PadFields.diff(edit, NativeProfile.fields(edit)))
        say("Native profile loaded into the edit buffer (backup \(folder.lastPathComponent)); reading back…")
    }

    /// RESTORE PAD: the edit buffer from the newest backup that is not a Native profile.
    func restorePadEditBuffer() {
        guard let io, midi.padConnected, let edit = pad.editBuffer else { readPad(); say("Read the pad first"); return }
        guard let folder = PadBackup.latest(), let original = try? PadBackup.load(folder.appendingPathComponent("edit.json")) else {
            say("No backup to restore")
            return
        }
        sendEdits(io, PadFields.diff(edit, original))
        say("Restored the edit buffer from \(folder.lastPathComponent); reading back…")
    }

    var nativeProfileLoaded: Bool { pad.editBuffer.map(NativeProfile.isApplied) ?? false }

    private func sendEdits(_ io: MidiIO, _ changes: [(index: Int, value: Int)]) {
        for c in changes { _ = io.sendToPad(PadSysex.editMessage(index: c.index, value: c.value)) }
        pad.apply(changes)
        readPad()
    }

    /// SWITCH PAD SLOT: Program Change slot−1 (verified on the pad 2026-11-05: PC 0–3 = slots 1–4, any channel),
    /// then a read-back confirms the edit buffer now equals that slot. Nothing is written.
    func selectPadSlot(_ slot: Int) {
        guard MappingConstants.hardwareSlots.contains(slot) else { return }
        guard let io, midi.padConnected else { say("BopPad not connected: pad slot \(slot) not selected"); return }
        io.sendChannelToPad([0xC0 + UInt8(AppConstants.Pad.programChannel - 1), UInt8(slot - 1)])
        slotRequest = slot
        say("Selecting pad slot \(slot)…")
        DispatchQueue.main.asyncAfter(deadline: .now() + AppConstants.Pad.programSettleSeconds) { [weak self] in self?.readPad() }
    }

    /// STORE TO PAD SLOT (explicitly confirmed in the UI): the pad's edit buffer, matched to the active preset as
    /// WRITE TO PAD would, written into stored slot 1–4. The preset remembers the slot; SWITCH then selects it.
    func storeToPadSlot(_ slot: Int) {
        guard let io, midi.padConnected, MappingConstants.hardwareSlots.contains(slot) else { say("BopPad not connected"); return }
        guard let fields = pad.editBuffer, let old = pad.slots[slot - 1] else { readPad(); say("Read the pad first, then store again"); return }
        do { try AppModel.backup(old, slot: slot) } catch { say("Not stored: could not back up slot \(slot) (\(error.localizedDescription))"); return }
        var stored = PadMatch.fieldsToWrite(fields, preset)
        stored = PadFields.withName(stored, preset.name)
        guard io.sendToPad(PadSysex.presetMessage(stored, slot: slot)) else { say("Could not send to the pad"); return }
        preset.global.input = PadMatch.inputToWrite(preset)
        preset.hardwareSlot = slot
        say("Stored “\(preset.name)” in pad slot \(slot); reading back…")
        selectPadSlot(slot)
    }

    /// Saves a slot's fields before it is overwritten (`~/Documents/AVO BOP/Backups/boppad-slot<n>-<time>.json`).
    private static func backup(_ fields: [Int], slot: Int) throws {
        let url = AppConstants.backupsFolder.appendingPathComponent("boppad-slot\(slot)-\(PadBackup.stamp()).json")
        try PadBackup.save(fields, slot: slot, to: url)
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
        if let slot = slotRequest {
            slotRequest = nil
            say(pad.matchingSlot == slot ? "Pad slot \(slot) active (confirmed by read-back)"
                : "Pad slot \(slot) requested, but the edit buffer does not match it")
            return
        }
        say("Read the BopPad\(pad.firmware.map { " (firmware \($0))" } ?? ""): " +
            (pad.editBuffer.map { PadState.summary($0).map { $0.components(separatedBy: "  modline1")[0] }.joined(separator: " · ") } ?? ""))
    }

    // MARK: messages and the snapshot demo

    private func say(_ text: String) { message = text }

    /// Sets what the snapshot shows (no MIDI in snapshot mode).
    func showDemo(status: MidiStatus, live demo: LiveSnapshot, message text: String, tab shown: AppTab,
                  lab demoLab: LabSnapshot = LabSnapshot()) {
        midi = status
        live = demo
        lab = demoLab
        message = text
        tab = shown
    }
}
