/// Result of reading a preset document: `ok` is false only when it is not an AVO BOP preset at all; otherwise every
/// bad field is listed in `errors` and replaced by its default.
struct ValidationResult {
    let ok: Bool
    let preset: Preset
    let errors: [String]
}

/// Checks a preset document field by field, as core.js validatePreset does (docs/MAPPING.md "Validation").
struct PresetValidator {
    let catalog: ParamCatalog
    private var errors: [String] = []

    init(catalog: ParamCatalog) { self.catalog = catalog }

    /// Validates a parsed preset; fills missing fields, drops unknown ones, migrates version 1.
    /// - Parameter raw: the parsed JSON document
    /// - Returns: the preset and the list of field errors
    static func validate(_ raw: JSON, catalog: ParamCatalog) -> ValidationResult {
        var v = PresetValidator(catalog: catalog)
        return v.run(raw)
    }

    private mutating func run(_ input: JSON) -> ValidationResult {
        let rytm = TargetInfo.of(.rytm, catalog)
        let fallback = PresetDefaults.preset(rytm)
        guard input.isObject, input["format"]?.string == MappingConstants.presetFormat else {
            return ValidationResult(ok: false, preset: fallback,
                                    errors: ["not an AVO BOP preset (format must be '\(MappingConstants.presetFormat)')"])
        }
        guard let version = input["version"]?.number, version <= Double(MappingConstants.presetVersion) else {
            let shown = input["version"]?.number.map { String(Int($0)) } ?? "undefined"
            return ValidationResult(ok: false, preset: fallback,
                                    errors: ["preset version \(shown) is newer than this AVO BOP (\(MappingConstants.presetVersion))"])
        }
        var targetId = TargetID.rytm
        if let t = input["target"] {
            guard let s = t.string, let id = TargetID(rawValue: s) else {
                return ValidationResult(ok: false, preset: fallback, errors: ["unknown target '\(t.string ?? "?")' (rytm or dthing)"])
            }
            targetId = id
        }
        let target = TargetInfo.of(targetId, catalog)
        var p = PresetDefaults.preset(target)
        let raw = version < 2 ? PresetValidator.migrateV1(input, rytm) : input
        if let name = raw["name"]?.string, !name.isEmpty { p.name = String(name.prefix(MappingConstants.presetNameLength)) }
        p.selected = readInt(raw, "selected", 0, 3, 0, "")
        readGlobal(raw["global"] ?? .object([]), &p.global)
        let count = target.instruments.count
        if let insts = raw["instruments"] {
            if let list = insts.array, list.count == count {
                for i in 0..<count { p.instruments[i] = readInstrument(target, list[i], i) }
            } else { errors.append("instruments must list \(count) entries") }
        }
        if let quads = raw["quadrants"] {
            if let list = quads.array, list.count == 4 {
                for q in 0..<4 { p.quadrants[q] = readQuadrant(target, list[q], q) }
            } else { errors.append("quadrants must list 4 entries (A-D)") }
        }
        p.id = readString(raw, "id", 64, "")
        p.destination = readString(raw, "destination", 128, "")
        p.hardwareSlot = readInt(raw, "hardwareSlot", 0, MappingConstants.hardwareSlots.upperBound, 0, "")
        p.tempo = readNum(raw, "tempo", RollLimits.tempo.lowerBound, RollLimits.tempo.upperBound, RollLimits.defaultTempo, "")
        return ValidationResult(ok: true, preset: p, errors: errors)
    }

    /// An optional text field (D14); too long is cut, another type is an error.
    private mutating func readString(_ src: JSON, _ key: String, _ maxLength: Int, _ at: String) -> String {
        guard let value = src[key] else { return "" }
        guard let s = value.string else { errors.append("\(at)\(key) must be text"); return "" }
        return String(s.prefix(maxLength))
    }

    private mutating func readAction(_ target: TargetInfo, _ raw: JSON, _ at: String) -> String {
        let id = readString(raw, "action", 32, at)
        guard !id.isEmpty, target.action(id) == nil else { return id }
        errors.append("\(at)action '\(id)' is not a \(target.label) action")
        return ""
    }

    // MARK: field readers (core.js readInt / readNum / readEnum)

    private mutating func readInt(_ src: JSON, _ key: String, _ lo: Int, _ hi: Int, _ dflt: Int, _ at: String) -> Int {
        guard let value = src[key] else { return dflt }
        guard let v = value.number, v.rounded() == v, v >= Double(lo), v <= Double(hi) else {
            errors.append("\(at)\(key) must be an integer \(lo)-\(hi)")
            return dflt
        }
        return Int(v)
    }

    private mutating func readIndex(_ src: JSON, _ index: Int, _ lo: Int, _ hi: Int, _ dflt: Int, _ at: String) -> Int {
        guard let v = src[index]?.number, v.rounded() == v, v >= Double(lo), v <= Double(hi) else {
            errors.append("\(at)\(index) must be an integer \(lo)-\(hi)")
            return dflt
        }
        return Int(v)
    }

    private mutating func readNum(_ src: JSON, _ key: String, _ lo: Double, _ hi: Double, _ dflt: Double, _ at: String) -> Double {
        guard let value = src[key] else { return dflt }
        guard let v = value.number, v.isFinite, v >= lo, v <= hi else {
            errors.append("\(at)\(key) must be a number \(JSONNumber.text(lo))-\(JSONNumber.text(hi))")
            return dflt
        }
        return v
    }

    private mutating func readEnum<E: RawRepresentable & CaseIterable>(_ src: JSON, _ key: String, _ allowed: [E], _ dflt: E,
                                                                       _ at: String) -> E where E.RawValue == String {
        guard let value = src[key] else { return dflt }
        guard let s = value.string, let e = E(rawValue: s), allowed.contains(where: { $0.rawValue == e.rawValue }) else {
            errors.append("\(at)\(key) must be one of \(allowed.map(\.rawValue).joined(separator: "/"))")
            return dflt
        }
        return e
    }

    // MARK: sections

    private mutating func readGlobal(_ g: JSON, _ pg: inout GlobalSettings) {
        let at = "global."
        pg.outputMode = readEnum(g, "outputMode", OutputMode.allCases, pg.outputMode, at)
        pg.autoChannel = readInt(g, "autoChannel", 1, 16, pg.autoChannel, at)
        pg.fxChannel = readInt(g, "fxChannel", 0, 16, pg.fxChannel, at)
        pg.perfChannel = readInt(g, "perfChannel", 0, 16, pg.perfChannel, at)
        pg.normalTriggerChannel = readEnum(g, "normalTriggerChannel", ChannelRoute.allCases, pg.normalTriggerChannel, at)
        pg.chromaticChannel = readEnum(g, "chromaticChannel", ChannelRoute.allCases, pg.chromaticChannel, at)
        if let tc = g["trackChannels"] {
            if let list = tc.array, list.count == 12 {
                for t in 0..<12 { pg.trackChannels[t] = readIndex(tc, t, 0, 16, pg.trackChannels[t], "global.trackChannels.") }
            } else { errors.append("global.trackChannels must list 12 channels") }
        }
        let gi = g["input"] ?? .object([])
        for source in InputProfile.sources {
            pg.input[source] = readInputSpec(gi[source.rawValue], pg.input[source], "global.input.\(source.rawValue).")
        }
        if let v = gi["acceptChannelPressure"] { pg.input.acceptChannelPressure = v.truthy }
        if let v = gi["acceptPolyPressure"] { pg.input.acceptPolyPressure = v.truthy }
    }

    private mutating func readInputSpec(_ raw: JSON?, _ dflt: InputSpec, _ at: String) -> InputSpec {
        guard let raw else { return dflt }
        guard raw.isObject else { errors.append("\(at)is not an object"); return dflt }
        let type = readEnum(raw, "type", InputType.allCases, dflt.type, at)
        let cc = type == .cc ? readInt(raw, "cc", 0, 127, dflt.type == .cc ? dflt.cc : 20, at) : 0
        return InputSpec(type: type, cc: cc)
    }

    private mutating func readInstrument(_ target: TargetInfo, _ raw: JSON, _ index: Int) -> Instrument {
        var inst = Instrument(id: target.instruments[index])
        let at = "instruments.\(inst.id)."
        guard raw.isObject else { errors.append("\(at)is not an object"); return inst }
        if let id = raw["id"], id.string != inst.id { errors.append("\(at)id '\(id.string ?? "?")' is out of order") }
        if let machine = raw["machine"], machine.truthy {
            let name = machine.string ?? ""
            if (target.db.trackMachines[inst.id] ?? []).contains(name) { inst.machine = name }
            else { errors.append("\(at)machine '\(name)' cannot load on \(inst.id)") }
        }
        return inst
    }

    private mutating func readQuadrant(_ target: TargetInfo, _ raw: JSON, _ q: Int) -> Quadrant {
        let d = PresetDefaults.quadrant(target, q)
        let at = "quadrants.\(MappingConstants.quadrantLetters[q])."
        guard raw.isObject else { errors.append("\(at)is not an object"); return d }
        let modes: [TriggerMode] = target.chromatic ? [.normal, .chromatic] : [.normal]
        return Quadrant(
            id: MappingConstants.quadrantLetters[q],
            channel: readInt(raw, "channel", 1, 16, d.channel, at),
            note: readInt(raw, "note", -1, 127, d.note, at),
            instrument: readInt(raw, "instrument", 0, target.instruments.count - 1, d.instrument, at),
            triggerMode: readEnum(raw, "triggerMode", modes, d.triggerMode, at),
            triggerNote: readInt(raw, "triggerNote", MappingConstants.autoNote, 127, d.triggerNote, at),
            chromaticNote: readInt(raw, "chromaticNote", MappingConstants.chromaticLow, MappingConstants.chromaticHigh,
                                   d.chromaticNote, at),
            mods: readMods(target, raw["mods"], d.mods, at),
            label: readString(raw, "label", MappingConstants.labelLength, at),
            action: readAction(target, raw, at),
            roll: readRoll(raw["roll"], d.roll, at + "roll."))
    }

    /// The optional pressure roll; a file without one keeps the default (off).
    private mutating func readRoll(_ raw: JSON?, _ d: RollSettings, _ at: String) -> RollSettings {
        guard let raw else { return d }
        guard raw.isObject else { errors.append("\(at)is not an object"); return d }
        return RollSettings(
            enabled: raw["enabled"]?.truthy ?? d.enabled,
            threshold: readNum(raw, "threshold", RollLimits.threshold.lowerBound, RollLimits.threshold.upperBound, d.threshold, at),
            holdMs: readInt(raw, "holdMs", RollLimits.holdMs.lowerBound, RollLimits.holdMs.upperBound, d.holdMs, at),
            division: readEnum(raw, "division", RollDivision.allCases, d.division, at),
            followPressure: raw["followPressure"]?.truthy ?? d.followPressure)
    }

    private mutating func readMods(_ target: TargetInfo, _ raw: JSON?, _ dflt: [ModSlot], _ at: String) -> [ModSlot] {
        (0..<MappingConstants.slotsPerQuadrant).map { s in
            guard let list = raw?.array, s < list.count else { return dflt[s] }
            return readSlot(target, list[s], "\(at)mods.\(s + 1).")
        }
    }

    private mutating func readSlot(_ target: TargetInfo, _ raw: JSON, _ at: String) -> ModSlot {
        let d = PresetDefaults.slot()
        guard raw.isObject else { errors.append("\(at)is not an object"); return d }
        var s = ModSlot()
        s.enabled = raw["enabled"].map(\.truthy) ?? d.enabled
        s.source = readEnum(raw, "source", ModSource.allCases, d.source, at)
        if let dest = raw["dest"], dest.string != "" {
            let id = dest.string ?? ""
            if target.has(id) { s.dest = id } else { errors.append("\(at)dest '\(id)' is not in the \(target.label) parameter database") }
        }
        let param = catalog.byId[s.dest]
        let top = param?.high ?? 127
        s.min = readInt(raw, "min", 0, MappingConstants.maxValue14, d.min, at)
        s.max = readInt(raw, "max", 0, MappingConstants.maxValue14, Swift.min(d.max, top), at)
        s.gain = readNum(raw, "gain", 0, 4, d.gain, at)
        s.offset = readNum(raw, "offset", -1, 1, d.offset, at)
        s.curve = readEnum(raw, "curve", Curve.allCases, d.curve, at)
        s.invert = raw["invert"]?.truthy ?? false
        s.smoothing = readNum(raw, "smoothing", 0, 0.99, d.smoothing, at)
        s.channel = readInt(raw, "channel", 0, 16, d.channel, at)
        s.release = readEnum(raw, "release", ReleaseMode.allCases, d.release, at)
        s.base = readInt(raw, "base", 0, MappingConstants.maxValue14, d.base, at)
        if let original = raw["original"], original != .null { s.original = readOptionalInt(raw, "original", at) }
        if param?.encoding.type == .band {
            // a few named options (D-Thing): a 0–127 window left from another destination would pin most of the
            // source's travel on the last option, so the window is pulled inside the options
            s.min = Swift.min(s.min, top); s.max = Swift.min(s.max, top); s.base = Swift.min(s.base, top)
        }
        if s.dest.isEmpty || s.source == .off { s.enabled = false }
        return s
    }

    private mutating func readOptionalInt(_ raw: JSON, _ key: String, _ at: String) -> Int? {
        guard let v = raw[key]?.number, v.rounded() == v, v >= 0, v <= Double(MappingConstants.maxValue14) else {
            errors.append("\(at)\(key) must be an integer 0-\(MappingConstants.maxValue14)")
            return nil
        }
        return Int(v)
    }

    // MARK: version 1

    /// Version 1 kept trigger notes and modulations per instrument: quadrant A takes the selected instrument's, the
    /// others keep their defaults but adopt the v1 settings of the instrument they are assigned to.
    static func migrateV1(_ raw: JSON, _ rytm: TargetInfo) -> JSON {
        var v2 = raw
        let insts = raw["instruments"]?.array ?? []
        var quads: [JSON] = []
        for q in 0..<4 {
            var d = PresetDefaults.quadrant(rytm, q)
            if q == 0, let sel = raw["selected"]?.number, sel >= 0, sel < 12, sel.rounded() == sel { d.instrument = Int(sel) }
            var quad = d.json
            if d.instrument < insts.count, insts[d.instrument].isObject {
                let old = insts[d.instrument]
                if let v = old["triggerMode"] { quad.set("triggerMode", v) }
                if let v = old["chromaticNote"] { quad.set("chromaticNote", v) }
                if let n = old["triggerNote"]?.number, n.isFinite, n != Double(d.instrument) { quad.set("triggerNote", .number(n)) }
                if let v = old["mods"] { quad.set("mods", v) }
            }
            quads.append(quad)
        }
        v2.set("version", .number(2))
        v2.set("selected", .number(0))
        v2.set("quadrants", .array(quads))
        return v2
    }
}

/// Number formatting for error messages, as JavaScript prints them (1 not 1.0).
enum JSONNumber {
    static func text(_ v: Double) -> String { v.rounded() == v ? String(Int(v)) : String(v) }
}
