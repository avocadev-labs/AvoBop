import Foundation

/// A parsed JSON value. Presets are validated field by field from this (docs/MAPPING.md: bad fields fall back to their
/// default and are reported), so the raw document is kept typed instead of going through `Any`.
/// Objects keep their key order so written presets read like the ones the Max device writes.
enum JSON: Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([(key: String, value: JSON)])

    static func == (a: JSON, b: JSON) -> Bool {
        switch (a, b) {
        case (.null, .null): return true
        case let (.bool(x), .bool(y)): return x == y
        case let (.number(x), .number(y)): return x == y
        case let (.string(x), .string(y)): return x == y
        case let (.array(x), .array(y)): return x == y
        case let (.object(x), .object(y)):
            return x.count == y.count && x.allSatisfy { pair in y.contains { $0.key == pair.key && $0.value == pair.value } }
        default: return false
        }
    }

    /// The value under `key` of an object; nil when absent or when this is not an object.
    subscript(key: String) -> JSON? {
        guard case .object(let pairs) = self else { return nil }
        return pairs.first { $0.key == key }?.value
    }

    /// The element at `index` of an array; nil when out of range or when this is not an array.
    subscript(index: Int) -> JSON? {
        guard case .array(let items) = self, index >= 0, index < items.count else { return nil }
        return items[index]
    }

    var number: Double? { if case .number(let v) = self { return v }; return nil }
    var string: String? { if case .string(let v) = self { return v }; return nil }
    var array: [JSON]? { if case .array(let v) = self { return v }; return nil }
    var isObject: Bool { if case .object = self { return true }; return false }

    /// JavaScript truthiness (`!!value`), which core.js applies to flags such as `enabled` and `invert`.
    var truthy: Bool {
        switch self {
        case .null: return false
        case .bool(let v): return v
        case .number(let v): return v != 0 && !v.isNaN
        case .string(let v): return !v.isEmpty
        case .array, .object: return true
        }
    }

    /// Sets or appends `key` in an object (no effect on other kinds).
    mutating func set(_ key: String, _ value: JSON) {
        guard case .object(var pairs) = self else { return }
        if let i = pairs.firstIndex(where: { $0.key == key }) { pairs[i].value = value } else { pairs.append((key, value)) }
        self = .object(pairs)
    }
}

extension JSON: Decodable {
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSON].self) { self = .array(v) }
        else {
            let dict = try c.decode([String: JSON].self)
            self = .object(dict.keys.sorted().map { ($0, dict[$0] ?? .null) })
        }
    }

    /// Parses UTF-8 JSON text.
    /// - Parameter data: the document
    /// - Returns: the value; throws on malformed JSON
    static func parse(_ data: Data) throws -> JSON { try JSONDecoder().decode(JSON.self, from: data) }
}

extension JSON {
    /// Pretty JSON with a one-space indent, the layout of the presets the Max device writes.
    func serialized(indent: String = "") -> String {
        let inner = indent + " "
        switch self {
        case .null: return "null"
        case .bool(let v): return v ? "true" : "false"
        case .number(let v): return JSON.format(v)
        case .string(let v): return JSON.quote(v)
        case .array(let items):
            if items.isEmpty { return "[]" }
            return "[\n" + items.map { inner + $0.serialized(indent: inner) }.joined(separator: ",\n") + "\n" + indent + "]"
        case .object(let pairs):
            if pairs.isEmpty { return "{}" }
            return "{\n" + pairs.map { inner + JSON.quote($0.key) + ": " + $0.value.serialized(indent: inner) }
                .joined(separator: ",\n") + "\n" + indent + "}"
        }
    }

    private static func format(_ v: Double) -> String {
        if v.rounded() == v && abs(v) < 1e15 { return String(Int64(v)) }
        return String(v)
    }

    private static func quote(_ s: String) -> String {
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if u.value < 0x20 { out += String(format: "\\u%04x", u.value) } else { out.unicodeScalars.append(u) }
            }
        }
        return out + "\""
    }

    /// Deep merge as the fixtures define it: objects merge key by key, an object patches an array by index keys
    /// ("0", "1", …), anything else replaces the value.
    func merged(with patch: JSON) -> JSON {
        guard case .object(let patchPairs) = patch else { return patch }
        switch self {
        case .object:
            var out = self
            for (key, value) in patchPairs { out.set(key, self[key].map { $0.mergedChild(value) } ?? value) }
            return out
        case .array(var items):
            for (key, value) in patchPairs {
                guard let i = Int(key), i >= 0, i < items.count else { continue }
                items[i] = items[i].mergedChild(value)
            }
            return .array(items)
        default:
            return patch
        }
    }

    private func mergedChild(_ patch: JSON) -> JSON {
        if patch.isObject, isObject || array != nil { return merged(with: patch) }
        return patch
    }
}
