/// Preset → JSON in core.js's key order, so files written here and by the Max device look alike.
extension Preset {
    /// The preset as a JSON document (`format`, `version` 3, every field).
    var json: JSON {
        .object([
            ("format", .string(MappingConstants.presetFormat)),
            ("version", .number(Double(MappingConstants.presetVersion))),
            ("target", .string(target.rawValue)),
            ("name", .string(name)),
            ("selected", .number(Double(selected))),
            ("global", global.json),
            ("instruments", .array(instruments.map { .object([("id", .string($0.id)), ("machine", .string($0.machine))]) })),
            ("quadrants", .array(quadrants.map(\.json))),
            ("id", .string(id)),
            ("destination", .string(destination)),
            ("hardwareSlot", num(hardwareSlot)),
            ("tempo", .number(tempo)),
            ("profile", .object([("device", .string(TargetID.deviceName(target))),
                                 ("version", num(MappingConstants.profileVersion))])),
        ])
    }
}

private func num(_ v: Int) -> JSON { .number(Double(v)) }

extension GlobalSettings {
    var json: JSON {
        .object([
            ("outputMode", .string(outputMode.rawValue)),
            ("autoChannel", num(autoChannel)),
            ("fxChannel", num(fxChannel)),
            ("perfChannel", num(perfChannel)),
            ("trackChannels", .array(trackChannels.map(num))),
            ("normalTriggerChannel", .string(normalTriggerChannel.rawValue)),
            ("chromaticChannel", .string(chromaticChannel.rawValue)),
            ("input", input.json),
        ])
    }
}

extension InputProfile {
    var json: JSON {
        var pairs: [(key: String, value: JSON)] = InputProfile.sources.map { source in
            let spec = self[source]
            var fields: [(key: String, value: JSON)] = [("type", .string(spec.type.rawValue))]
            if spec.type == .cc { fields.append(("cc", num(spec.cc))) }
            return (source.rawValue, .object(fields))
        }
        pairs.append(("acceptChannelPressure", .bool(acceptChannelPressure)))
        pairs.append(("acceptPolyPressure", .bool(acceptPolyPressure)))
        return .object(pairs)
    }
}

extension Quadrant {
    var json: JSON {
        .object([
            ("id", .string(id)),
            ("channel", num(channel)),
            ("note", num(note)),
            ("instrument", num(instrument)),
            ("triggerMode", .string(triggerMode.rawValue)),
            ("triggerNote", num(triggerNote)),
            ("chromaticNote", num(chromaticNote)),
            ("mods", .array(mods.map(\.json))),
            ("label", .string(label)),
            ("action", .string(action)),
        ] + rollFields)
    }

    /// Roll fields, each written only when it differs from the default: files without a roll stay as they were.
    private var rollFields: [(key: String, value: JSON)] {
        var out: [(key: String, value: JSON)] = roll ? [("roll", .bool(true))] : []
        if rollThreshold != AppConstants.Roll.startPressure { out.append(("rollThreshold", .number(rollThreshold))) }
        if rollHoldMs != Quadrant.defaultRollHoldMs { out.append(("rollHoldMs", num(rollHoldMs))) }
        return out
    }
}

extension ModSlot {
    var json: JSON {
        .object([
            ("enabled", .bool(enabled)),
            ("source", .string(source.rawValue)),
            ("dest", .string(dest)),
            ("min", num(min)),
            ("max", num(max)),
            ("gain", .number(gain)),
            ("offset", .number(offset)),
            ("curve", .string(curve.rawValue)),
            ("invert", .bool(invert)),
            ("smoothing", .number(smoothing)),
            ("channel", num(channel)),
            ("release", .string(release.rawValue)),
            ("base", num(base)),
            ("original", original.map(num) ?? .null),
        ])
    }
}
