// boppad.js — the BopPad's own preset format and SysEx messages, as the Keith McMillen BopPad Editor 1.1.1 speaks them
// (docs/BOPPAD_PROTOCOL.md), plus the translation between a BopPad preset and AVO BOP's input profile. ES5, no Max
// calls; build_device.py appends it to core.js for the panel and the editor. A pad preset is kept as its 448 raw
// one-byte fields ("fields"), so bytes AVO BOP does not show (reserved, firmware, crosstalk, …) survive a round trip.

var PAD_FIELDS = 448;
var PAD_HEADER = [0xF0, 0x00, 0x01, 0x5F, 0x7A, 0x75, 0x00];
var PAD_DUMP_LENGTH = 522;              // a preset reply from firmware 3.x: F0 + 65 packed groups + F7
var PAD_SLOTS = 4;                      // stored presets 1-4; 0 = the edit buffer
var PAD_QUAD_BASE = 16, PAD_QUAD_SIZE = 104, PAD_MODLINE_BASE = 32, PAD_MODLINE_SIZE = 12, PAD_NAME_BASE = 432;
var PAD_NAME_LENGTH = 16;
var PAD_NOTES = 6, PAD_MODLINES = 6;

// per-quadrant field offsets (from the quadrant base)
var PQ = { onAmp: 0, offAmp: 1, deltaAmp: 4, density: 6, gain: 8, channel: 9, bank: 10, program: 11, fullVolume: 12,
    velocityOverride: 13, note: 26 };
// per-modline field offsets (from the modline base)
var PM = { type: 0, gainMsb: 1, gainLsb: 2, max: 3, min: 4, offset: 5, source: 6, curve: 7 };
var PAD_UNISON = 6;

var PAD_DENSITY = [{ id: 2, label: "Extreme" }, { id: 11, label: "High" }, { id: 15, label: "Medium" }, { id: 30, label: "Low" }];
var PAD_CURVES = ["Linear", "Log", "Exp", "Light", "Medium", "Hard", "Dynamic", "User 1", "User 2", "User 3", "User 4"];
// message type codes; 0-127 = that CC number
var PAD_TYPE = { note: -5, off: -1, chanpressure: -2, polypressure: -3, pitchbend: -4 };
// modline source codes (odd = the same source inverted) <-> core.js SOURCES
var PAD_SOURCE_CODES = { off: -1, velocity: 0, pressure: 2, initialRadius: 4, radius: 6, relativeRadius: 8 };

// The BopPad Editor's look (its style.css): each quadrant has its colour, the rest is flat grey with white text.
var PAD_QUAD_COLORS = [[0, 0.678, 0.937, 1], [0.604, 0.416, 0.678, 1], [0.925, 0, 0.549, 1], [0.945, 0.349, 0.165, 1]];
var PAD_GREYS = { window: [0.176, 0.176, 0.176, 1], border: [0.349, 0.349, 0.349, 1], panel: [0.392, 0.392, 0.392, 1],
    cell: [0.290, 0.290, 0.290, 1], inner: [0.31, 0.31, 0.31, 1], active: [0.067, 0.067, 0.067, 1] };
var PAD_FONT = { light: "Lato Light", regular: "Lato Regular", bold: "Lato Bold" };

/** Accent colours for quadrant q: {accent, dim (filled background), glow (halo)}. */
function padAccent(q) {
    var c = PAD_QUAD_COLORS[q] || PAD_QUAD_COLORS[1];
    return { accent: c, dim: [c[0] * 0.32, c[1] * 0.32, c[2] * 0.32, 1], glow: [c[0], c[1], c[2], 0.22] };
}

// ------------------------------------------------------------------ field addressing

function padClamp(v, lo, hi) { return v < lo ? lo : (v > hi ? hi : v); }

function padQuadField(q, name) { return PAD_QUAD_BASE + PAD_QUAD_SIZE * q + PQ[name]; }
function padNoteField(q, n) { return PAD_QUAD_BASE + PAD_QUAD_SIZE * q + PQ.note + n; }
function padModField(q, m, name) { return PAD_QUAD_BASE + PAD_QUAD_SIZE * q + PAD_MODLINE_BASE + PAD_MODLINE_SIZE * m + PM[name]; }

/** Field values as the device stores them: int8, except the gain fields, which are uint8. */
function padIsUnsigned(index) {
    if (index < PAD_QUAD_BASE || index >= PAD_NAME_BASE) return false;
    var rel = (index - PAD_QUAD_BASE) % PAD_QUAD_SIZE;
    if (rel === PQ.gain) return true;
    if (rel < PAD_MODLINE_BASE) return false;
    var m = (rel - PAD_MODLINE_BASE) % PAD_MODLINE_SIZE;
    return m === PM.gainMsb || m === PM.gainLsb;
}

function padSigned(index, byteValue) {
    var v = byteValue & 0xFF;
    return !padIsUnsigned(index) && v > 127 ? v - 256 : v;
}

/** The BopPad Editor's template for a new preset (its `I` object): plays nothing until notes are set.
 *  @param {number} [slot]  preset_num, 0 = edit buffer
 *  @return {number[]} 448 fields */
function padTemplate(slot) {
    var f = [slot || 0, 3, 0, 0, 16, -1, -1, 50, -1, 1, -1, -1, -1, -1, -1, -1];
    for (var q = 0; q < 4; q++) {
        f.push(6, 4, 0, 10, q === 0 ? 6 : 8, 4, 11, 5, 100, q, -1, -1, -1, -1);
        for (var r = 0; r < 12; r++) f.push(-1);
        for (var n = 0; n < PAD_NOTES; n++) f.push(-1);
        for (var m = 0; m < PAD_MODLINES; m++) f.push(m === 0 ? PAD_TYPE.note : PAD_TYPE.off, 0, 100, 127, 1, 0, -1, 0, -1, -1, -1, -1);
    }
    for (var c = 0; c < PAD_NAME_LENGTH; c++) f.push(0);
    return f;
}

// ------------------------------------------------------------------ 7-in-8 packing

/** Packs bytes 7 at a time: the seven low-7-bit bytes, then one byte whose bit k is the top bit of byte k.
 *  A partial last group is padded with zeros. */
function padPack(bytes) {
    var out = [];
    for (var i = 0; i < bytes.length; i += 7) {
        var msb = 0;
        for (var k = 0; k < 7; k++) {
            var b = i + k < bytes.length ? bytes[i + k] & 0xFF : 0;
            out.push(b & 0x7F);
            if (b & 0x80) msb |= 1 << k;
        }
        out.push(msb);
    }
    return out;
}

/** Inverse of padPack; returns raw unsigned bytes (a trailing partial group is ignored). */
function padUnpack(bytes) {
    var out = [];
    for (var i = 0; i + 8 <= bytes.length; i += 8) {
        for (var k = 0; k < 7; k++) out.push((bytes[i + k] & 0x7F) | ((bytes[i + 7] >> k) & 1 ? 0x80 : 0));
    }
    return out;
}

// ------------------------------------------------------------------ messages

function padFrame(cmd, sub, payload) {
    return PAD_HEADER.concat([0x01, cmd, sub], padPack([0xA1].concat(payload)), [0xF7]);
}

/** Asks for every preset: the BopPad answers with five dumps, the edit buffer first, then slots 1-4. */
function padRequestPresets() { return PAD_HEADER.concat([0x01, 0x33, 0x05, 0xF7]); }

/** A whole preset. slot 0 loads it into the edit buffer (heard at once, not stored); 1-4 store it.
 *  @param {number[]} fields  448 fields
 *  @param {number} slot      0-4, written into preset_num
 *  @return {number[]} 531 bytes */
function padPresetMessage(fields, slot) {
    var body = fields.slice(0, PAD_FIELDS), sum = 0;
    body[0] = slot;
    for (var i = 0; i < body.length; i++) sum = (sum + body[i]) & 0xFF;
    return padFrame(0x22, 0x20, [PAD_FIELDS >> 8, PAD_FIELDS & 0xFF].concat(body, [sum]));
}

/** One field of the edit buffer, applied by the pad at once (the editor's live edit).
 *  @return {number[]} 19 bytes */
function padEditMessage(index, value) {
    return padFrame(0x22, 0x21, [0x01, index >> 8, index & 0xFF, value]);
}

/** Reads a BopPad preset dump (replies have no maker header: everything after F0 is packed).
 *  @param {number[]} bytes  one complete SysEx message
 *  @return {?{slot: number, fields: number[]}} null when it is not a firmware 3.x preset dump */
function padParseDump(bytes) {
    if (bytes.length !== PAD_DUMP_LENGTH || bytes[0] !== 0xF0 || bytes[bytes.length - 1] !== 0xF7) return null;
    var raw = padUnpack(bytes.slice(1, bytes.length - 1)), fields = [];
    if (raw.length < PAD_FIELDS + 2) return null;
    for (var i = 0; i < PAD_FIELDS; i++) fields.push(padSigned(i, raw[i + 2]));
    if (fields[0] < 0 || fields[0] > PAD_SLOTS) return null;
    return { slot: fields[0], fields: fields };
}

// ------------------------------------------------------------------ reading fields for the UI

function padName(fields) {
    var s = "";
    for (var i = 0; i < PAD_NAME_LENGTH; i++) {
        var c = fields[PAD_NAME_BASE + i];
        if (c > 31 && c < 127) s += String.fromCharCode(c);
    }
    return s;
}

/** 1-10 as the editor shows it (stored as on/off amplitude thresholds). */
function padSensitivity(fields, q) { return padClamp(14 - fields[padQuadField(q, "offAmp")], 1, 10); }

function padModGain(fields, q, m) {
    return ((fields[padModField(q, m, "gainMsb")] & 0xFF) << 8) | (fields[padModField(q, m, "gainLsb")] & 0xFF);
}

/** A modline's message as {type, cc}: type = note | off | cc | chanpressure | polypressure | pitchbend. */
function padModType(fields, q, m) {
    var code = fields[padModField(q, m, "type")];
    if (code >= 0) return { type: "cc", cc: code };
    for (var k in PAD_TYPE) if (PAD_TYPE[k] === code) return { type: k, cc: -1 };
    return { type: "off", cc: -1 };
}

/** A modline's source as {source, invert}; source is one of core.js SOURCES. */
function padModSource(fields, q, m) {
    var code = fields[padModField(q, m, "source")];
    if (code < 0) return { source: "off", invert: false };
    var base = code - (code & 1);
    for (var k in PAD_SOURCE_CODES) if (PAD_SOURCE_CODES[k] === base) return { source: k, invert: (code & 1) === 1 };
    return { source: "off", invert: false };
}

// ------------------------------------------------------------------ editing (UI value -> raw field changes)

/** Turns one editor control into the raw field changes the BopPad Editor would make (several for sensitivity and
 *  modline gain). Values are clamped to what the editor allows.
 *  @param {number[]} fields  current fields (read for invert / type handling)
 *  @param {string} what      channel | bank | program | density | sensitivity | gain | fullVolume | velocityOverride |
 *                            note | modType | modCc | modSource | modInvert | modGain | modOffset | modCurve | modMin |
 *                            modMax | unison | name
 *  @param {number} q         quadrant 0-3
 *  @param {number} n         note or modline index (0-5) where it applies
 *  @param {*} value          the UI value (channel 1-16, gain 0.25-1.75 as ×100, …)
 *  @return {Array<number[]>} [[fieldIndex, value], …] */
function padChanges(fields, what, q, n, value) {
    var v = value;
    switch (what) {
    case "channel": return [[padQuadField(q, "channel"), padClamp(v, 1, 16) - 1]];
    case "bank": return [[padQuadField(q, "bank"), padClamp(v, -1, 127)]];
    case "program": return [[padQuadField(q, "program"), padClamp(v, -1, 127)]];
    case "density": return [[padQuadField(q, "density"), v]];
    case "sensitivity":
        v = padClamp(v, 1, 10);
        return [[padQuadField(q, "onAmp"), 26 - 2 * v], [padQuadField(q, "offAmp"), 14 - v], [padQuadField(q, "deltaAmp"), 2 * (14 - v)]];
    case "gain": return [[padQuadField(q, "gain"), padClamp(v, 25, 175)]];
    case "fullVolume": return [[padQuadField(q, "fullVolume"), v ? 1 : -1]];
    case "velocityOverride": return [[padQuadField(q, "velocityOverride"), v ? 1 : -1]];
    case "note": return [[padNoteField(q, n), padClamp(v, -1, 127)]];
    case "modType":
        if (n === 0) return [];                                  // modline 1 is always the note line
        if (v === "cc") { var old = padModType(fields, q, n); return [[padModField(q, n, "type"), old.type === "cc" ? old.cc : 0]]; }
        return [[padModField(q, n, "type"), PAD_TYPE[v] === undefined ? PAD_TYPE.off : PAD_TYPE[v]]];
    case "modCc": return n === 0 ? [] : [[padModField(q, n, "type"), padClamp(v, 0, 127)]];
    case "modSource":
        var code = PAD_SOURCE_CODES[v] === undefined ? -1 : PAD_SOURCE_CODES[v];
        if (code >= 0 && padModSource(fields, q, n).invert) code += 1;
        return [[padModField(q, n, "source"), code]];
    case "modInvert":
        var s = padModSource(fields, q, n);
        return s.source === "off" ? [] : [[padModField(q, n, "source"), PAD_SOURCE_CODES[s.source] + (v ? 1 : 0)]];
    case "modGain":
        v = padClamp(v, 10, 175);
        return [[padModField(q, n, "gainMsb"), v >> 8], [padModField(q, n, "gainLsb"), v & 0xFF]];
    case "modOffset": return [[padModField(q, n, "offset"), padClamp(v, 0, 127)]];
    case "modCurve": return [[padModField(q, n, "curve"), padClamp(v, 0, PAD_CURVES.length - 1)]];
    case "modMin": return [[padModField(q, n, "min"), padClamp(v, 0, 127)]];
    case "modMax": return [[padModField(q, n, "max"), padClamp(v, 0, 127)]];
    case "unison": return [[PAD_UNISON, v === -1 ? -1 : padClamp(v, 0, 3)]];
    case "name":
        var name = String(v), out = [];
        for (var c = 0; c < PAD_NAME_LENGTH; c++) {
            var code = c < name.length ? name.charCodeAt(c) : 0;
            out.push([PAD_NAME_BASE + c, code > 31 && code < 127 ? code : 0]);
        }
        return out;
    }
    return [];
}

/** Applies [[index, value], …] to a copy of fields. */
function padApply(fields, changes) {
    var f = fields.slice();
    for (var i = 0; i < changes.length; i++) f[changes[i][0]] = changes[i][1];
    return f;
}

// ------------------------------------------------------------------ BopPad preset <-> AVO BOP input

var PAD_INPUT_SOURCES = ["pressure", "radius", "initialRadius", "relativeRadius"];

/** What the pad preset sends, as AVO BOP's input profile and quadrant listening channels: for each source, the first
 *  modline carrying it (quadrant A first). A source no modline carries becomes "none".
 *  @return {{input: object, channels: number[], notes: number[]}} channels 1-16 per quadrant; notes = the note filter
 *          each quadrant needs (its first note when two quadrants share a channel, else -1) */
function padToInput(fields) {
    var input = {}, channels = [], notes = [];
    for (var s = 0; s < PAD_INPUT_SOURCES.length; s++) input[PAD_INPUT_SOURCES[s]] = { type: "none", cc: 0 };
    for (var q = 0; q < 4; q++) {
        channels.push(fields[padQuadField(q, "channel")] + 1);
        for (var m = 1; m < PAD_MODLINES; m++) {
            var src = padModSource(fields, q, m).source, msg = padModType(fields, q, m);
            if (!input[src] || input[src].type !== "none" || msg.type === "off" || msg.type === "note") continue;
            input[src] = { type: msg.type, cc: msg.type === "cc" ? msg.cc : 0 };
        }
    }
    for (q = 0; q < 4; q++) {
        var shared = false;
        for (var o = 0; o < 4; o++) if (o !== q && channels[o] === channels[q]) shared = true;
        notes.push(shared ? fields[padNoteField(q, 0)] : -1);
    }
    return { input: input, channels: channels, notes: notes };
}

/** Writes AVO BOP's expectations into a pad preset: each quadrant sends on the channel AVO BOP listens to, modline 1
 *  plays a note with velocity (the quadrant's note filter, or its own note, or C3+q when it has none), and modlines
 *  2-5 send pressure / radius / initial radius / relative radius the way the input profile reads them. Modline 6,
 *  sensitivity, gain, density and the name are left as they are.
 *  @param {number[]} fields  the pad preset to start from
 *  @param {object} preset    AVO BOP preset (quadrants[q].channel / note, global.input)
 *  @return {number[]} new fields */
function padFromInput(fields, preset) {
    var f = fields.slice(), input = preset.global.input;
    for (var q = 0; q < 4; q++) {
        var quad = preset.quadrants[q], note = quad.note;
        if (note < 0) note = f[padNoteField(q, 0)] >= 0 ? f[padNoteField(q, 0)] : 48 + q;
        f[padQuadField(q, "channel")] = quad.channel - 1;
        f[padNoteField(q, 0)] = note;
        f[padModField(q, 0, "type")] = PAD_TYPE.note;
        f[padModField(q, 0, "source")] = PAD_SOURCE_CODES.velocity;
        for (var s = 0; s < PAD_INPUT_SOURCES.length; s++) {
            var spec = input[PAD_INPUT_SOURCES[s]], m = s + 1;
            if (spec.type === "none") { f[padModField(q, m, "type")] = PAD_TYPE.off; f[padModField(q, m, "source")] = -1; continue; }
            f[padModField(q, m, "type")] = spec.type === "cc" ? spec.cc : PAD_TYPE[spec.type];
            f[padModField(q, m, "source")] = PAD_SOURCE_CODES[PAD_INPUT_SOURCES[s]];
            f[padModField(q, m, "gainMsb")] = 0;
            f[padModField(q, m, "gainLsb")] = 100;
            f[padModField(q, m, "min")] = 0;
            f[padModField(q, m, "max")] = 127;
            f[padModField(q, m, "offset")] = 0;
            f[padModField(q, m, "curve")] = 0;
        }
    }
    return f;
}

/** Field indices whose values differ: the live edits that turn a into b. */
function padDiff(a, b) {
    var out = [];
    for (var i = 1; i < PAD_FIELDS; i++) if (a[i] !== b[i]) out.push([i, b[i]]);
    return out;
}

if (typeof module !== "undefined") {
    module.exports = { PAD_FIELDS: PAD_FIELDS, PAD_DENSITY: PAD_DENSITY, PAD_CURVES: PAD_CURVES, PAD_TYPE: PAD_TYPE,
        PAD_SOURCE_CODES: PAD_SOURCE_CODES, PAD_UNISON: PAD_UNISON, padTemplate: padTemplate, padPack: padPack,
        padUnpack: padUnpack, padRequestPresets: padRequestPresets, padPresetMessage: padPresetMessage,
        padEditMessage: padEditMessage, padParseDump: padParseDump, padName: padName, padSensitivity: padSensitivity,
        padModGain: padModGain, padModType: padModType, padModSource: padModSource, padChanges: padChanges,
        padApply: padApply, padToInput: padToInput, padFromInput: padFromInput, padDiff: padDiff,
        padQuadField: padQuadField, padNoteField: padNoteField, padModField: padModField };
}
