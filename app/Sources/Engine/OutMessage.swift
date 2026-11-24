/// One outgoing MIDI message from the engine, with where it came from so the UI can flash the mapping row.
struct OutMessage: Equatable {
    /// Output channel 1–16.
    let channel: Int
    /// Wire bytes: one 2–3 byte message, or several concatenated for 14-bit values (cc14, NRPN).
    let bytes: [UInt8]
    /// Quadrant 0–3 that produced it (nil for a panic note-off).
    let quadrant: Int?
    /// Modulation slot 0–3, nil for a trigger note.
    let slot: Int?
    /// The value sent (velocity for notes, the parameter value for modulations).
    let value: Int
    /// A pressure-roll repeat (not the strike itself).
    var isRoll = false
}

/// Per-slot performance macro (core.js defaultMacro): Mod N On / Depth / Lo / Hi.
struct Macro: Equatable {
    var on = true
    var depth = 1.0
    var lo = 0.0
    var hi = 1.0
}

/// A dictionary that remembers insertion order, so iteration (smoothing ticks, panic note-offs) follows core.js,
/// whose object keys iterate in insertion order.
struct InsertionOrdered<Key: Hashable, Value> {
    private(set) var keys: [Key] = []
    private var values: [Key: Value] = [:]

    subscript(key: Key) -> Value? {
        get { values[key] }
        set {
            if let newValue {
                if values.updateValue(newValue, forKey: key) == nil { keys.append(key) }
            } else if values.removeValue(forKey: key) != nil {
                keys.removeAll { $0 == key }
            }
        }
    }

    var isEmpty: Bool { keys.isEmpty }

    mutating func removeAll() { keys = []; values = [:] }
}
