import Foundation

/// `*.avobop.json` files in ~/Documents/AVO BOP/Presets (shared with the Max device).
struct PresetStore {
    let catalog: ParamCatalog
    let folder: URL

    /// Preset files in the folder, by name.
    func files() -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.lastPathComponent.hasSuffix(AppConstants.presetExtension) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Reads and validates a preset file.
    /// - Returns: the validation result; throws when the file cannot be read or is not JSON
    func load(_ url: URL) throws -> ValidationResult {
        PresetValidator.validate(try JSON.parse(Data(contentsOf: url)), catalog: catalog)
    }

    /// Writes the preset as `<name>.avobop.json` (atomically), creating the folder when needed.
    /// - Returns: the file written
    func save(_ preset: Preset) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(PresetStore.fileName(preset.name))
        try Data((preset.json.serialized() + "\n").utf8).write(to: url, options: .atomic)
        return url
    }

    /// A file name for a preset name: path separators and leading dots removed.
    static func fileName(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespaces))
        return (cleaned.isEmpty ? "Untitled" : cleaned) + AppConstants.presetExtension
    }
}
