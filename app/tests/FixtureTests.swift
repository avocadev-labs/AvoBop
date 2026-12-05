import Foundation

/// Runs every case of shared/fixtures/mapping.json through MappingEngine: the Swift port must produce exactly the
/// bytes the contract lists (docs/MAPPING.md, D1).
enum FixtureTests {
    static func run(_ check: Check, repo: URL, catalog: ParamCatalog) throws {
        let doc = try JSON.parse(Data(contentsOf: repo.appendingPathComponent("shared/fixtures/mapping.json")))
        let cases = doc["cases"]?.array ?? []
        check.ok(cases.count >= 20, "fixtures loaded (\(cases.count) cases)")
        for c in cases {
            let name = c["name"]?.string ?? "?"
            let target = TargetID(rawValue: c["target"]?.string ?? "rytm") ?? .rytm
            let raw = PresetDefaults.preset(TargetInfo.of(target, catalog)).json.merged(with: c["preset"] ?? .object([]))
            let res = PresetValidator.validate(raw, catalog: catalog)
            check.eq(res.errors, [], "\(name): fixture preset is valid")
            let engine = MappingEngine(preset: res.preset, catalog: catalog)
            for (i, step) in (c["steps"]?.array ?? []).enumerated() {
                var out: [OutMessage] = []
                if let input = step["in"]?.array {
                    out = engine.route(input.map { UInt8($0.number ?? 0) }).out
                } else if let q = step["select"]?.number {
                    engine.select(Int(q)); continue
                } else if let assign = step["assign"]?.array {
                    engine.assign(Int(assign[0].number ?? 0), Int(assign[1].number ?? 0)); continue
                } else if let ms = step["tick"]?.number {
                    out = engine.tick(ms)
                }
                let expected = (step["out"]?.array ?? []).map { ($0.array ?? []).map { Int($0.number ?? -1) } }
                check.eq(out.map { $0.bytes.map(Int.init) }, expected, "\(name) / step \(i + 1)")
            }
        }
    }
}
