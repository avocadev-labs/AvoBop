import Foundation

/// One preset the app can switch to: a built-in, a saved file, or a saved file that overrides a built-in.
struct PresetEntry: Identifiable, Equatable {
    /// The preset's id; files from before D14 have none and use "file:<file name>".
    let id: String
    let preset: Preset
    let url: URL?
    let builtIn: Bool

    var name: String { preset.name }
    var target: TargetID { preset.target }
}

/// The software preset library: built-ins plus `*.avobop.json` files, keyed by preset id.
struct PresetLibrary {
    let store: PresetStore

    /// Every preset, built-ins first (a saved file with the same id replaces its built-in), then the other files.
    func entries() -> [PresetEntry] {
        var saved: [PresetEntry] = []
        for url in store.files() {
            guard let res = try? store.load(url), res.ok else { continue }
            saved.append(PresetEntry(id: PresetLibrary.entryId(res.preset, url), preset: res.preset, url: url, builtIn: false))
        }
        let builtIns = BuiltInPresets.all(store.catalog).map { p in
            saved.first { $0.id == p.id }.map { PresetEntry(id: $0.id, preset: $0.preset, url: $0.url, builtIn: true) }
                ?? PresetEntry(id: p.id, preset: p, url: nil, builtIn: true)
        }
        let builtInIds = Set(builtIns.map(\.id))
        return builtIns + saved.filter { !builtInIds.contains($0.id) }
    }

    /// The id an entry is known by.
    static func entryId(_ preset: Preset, _ url: URL?) -> String {
        preset.id.isEmpty ? "file:" + (url?.lastPathComponent ?? preset.name) : preset.id
    }

    /// Copies a preset file into the library under a free name (an existing file is never replaced).
    /// - Parameter url: the file to import
    /// - Returns: the imported preset and its new file; throws when it cannot be read or is not a preset
    func importFile(_ url: URL) throws -> (Preset, URL) {
        let res = try store.load(url)
        guard res.ok else { throw LibraryError.notAPreset(res.errors.first ?? url.lastPathComponent) }
        var preset = res.preset
        if preset.id.isEmpty || entries().contains(where: { $0.id == preset.id }) { preset.id = UUID().uuidString }
        var name = preset.name, n = 2
        while FileManager.default.fileExists(atPath: store.folder.appendingPathComponent(PresetStore.fileName(name)).path) {
            name = "\(preset.name.prefix(MappingConstants.presetNameLength - 3)) \(n)"
            n += 1
        }
        preset.name = name
        return (preset, try store.save(preset))
    }

    /// Writes a preset to any location (EXPORT).
    func export(_ preset: Preset, to url: URL) throws {
        try Data((preset.json.serialized() + "\n").utf8).write(to: url, options: .atomic)
    }

    enum LibraryError: LocalizedError {
        case notAPreset(String)
        var errorDescription: String? {
            switch self { case .notAPreset(let why): return "not an AVO BOP preset: \(why)" }
        }
    }
}
