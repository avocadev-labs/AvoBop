import Foundation

/// The software preset library in a scratch folder, and the pad-slot helpers SWITCH and STORE rely on.
enum LibraryTests {
    static func run(_ check: Check, repo: URL, catalog: ParamCatalog) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("avobop-library-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PresetStore(catalog: catalog, folder: folder)
        let library = PresetLibrary(store: store)
        check.eq(library.entries().map(\.id), BuiltInPresets.rytmIds + BuiltInPresets.dthingIds, "an empty folder lists the six built-ins")

        var ar1 = BuiltInPresets.rytm(catalog)[0]
        ar1.quadrants[2].mods[0].max = 90
        _ = try store.save(ar1)
        try FileManager.default.copyItem(at: repo.appendingPathComponent("shared/presets/Default.avobop.json"),
                                         to: folder.appendingPathComponent("Default.avobop.json"))
        let entries = library.entries()
        check.eq(entries.count, 7, "a saved built-in replaces it; a file without id is added")
        check.eq(entries[0].preset.quadrants[2].mods[0].max, 90, "AR 1 comes from its saved file")
        check.eq([entries[0].builtIn, entries[0].url != nil], [true, true], "and is still listed as a built-in")
        check.eq(entries.last?.id, "file:Default.avobop.json", "a pre-D14 file is known by its file name")

        let (imported, file) = try library.importFile(folder.appendingPathComponent("Default.avobop.json"))
        check.eq(file.lastPathComponent, "Default 2.avobop.json", "import never replaces a file of the same name")
        check.ok(!imported.id.isEmpty, "an imported preset gets an id")
        check.eq(library.entries().count, 8, "and joins the library")

        var pad = PadState()
        var fields = Array(repeating: 0, count: PadSysex.fieldCount)
        pad.requested()
        for slot in 0...PadSysex.storedSlots {
            fields[0] = slot
            fields[PadFields.note(0, 0)] = slot == 0 ? 42 : 40 + slot   // the edit buffer equals slot 2
            pad.receive(PadSysex.dump(fields))
        }
        check.eq(pad.matchingSlot, 2, "the edit buffer is recognised as stored slot 2")
        let named = PadFields.withName(fields, "AR 1 — Drum Group 1")
        check.eq(PadFields.name(named), "AR 1  Drum Group", "pad names keep printable ASCII, 16 characters")
    }
}
