// AVO BOP mapping engine: every BopPad -> Analog Rytm rule as plain functions over a state object. No Max calls,
// so node runs it against shared/fixtures and the macOS app can reproduce it from docs/MAPPING.md.
// The BopPad's four physical quadrants (A-D) are the unit of mapping: each one is assigned a Rytm instrument and
// carries its own trigger note, input channel and four modulation slots. ES5 only (Max's classic js engine).
// A preset's `target` says what the quadrants play: "rytm" (default) or "dthing" (the D-Thing device's BOP mode).

var DB = (typeof RYTM_DB !== "undefined") ? RYTM_DB : require("../../shared/params/rytm_params.json");
var DTHING = (typeof DTHING_DB !== "undefined") ? DTHING_DB : require("../../shared/params/dthing_params.json");

var PRESET_FORMAT = "avobop.preset";
var PRESET_VERSION = 3;                     // 3 added `target`; 2 moved mappings into the quadrants
var INSTRUMENTS = ["BD", "SD", "RS", "CP", "BT", "LT", "MT", "HT", "CH", "OH", "CY", "CB"];
var QUADRANTS = ["A", "B", "C", "D"];
var DEFAULT_QUAD_INSTRUMENTS = [0, 1, 8, 9];   // A BD, B SD, C CH, D OH

// What a quadrant can be assigned to, the note that triggers it (AUTO_NOTE) and where its modulations go. On the
// D-Thing the "instruments" are its eight steps (MIDI Mode notes) and the destinations CC16-18; it has one channel.
var TARGETS = {
    rytm: { id: "rytm", label: "Rytm", db: DB, instruments: INSTRUMENTS, notes: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11],
        quadInstruments: DEFAULT_QUAD_INSTRUMENTS, chromatic: true },
    dthing: { id: "dthing", label: "D-Thing", db: DTHING, instruments: DTHING.steps, notes: DTHING.stepNotes,
        quadInstruments: [0, 1, 2, 3], chromatic: false }
};

/** The target a preset plays (rytm when the preset has none). */
function targetOf(preset) { return TARGETS[preset.target] || TARGETS.rytm; }

function inTarget(target, paramId) {
    for (var i = 0; i < target.db.params.length; i++) if (target.db.params[i].id === paramId) return true;
    return false;
}
var SOURCES = ["off", "velocity", "pressure", "radius", "initialRadius", "relativeRadius"];
var SOURCE_LABELS = { off: "Off", velocity: "Velocity", pressure: "Pressure", radius: "Radius",
    initialRadius: "Init Radius", relativeRadius: "Rel Radius" };
var CURVES = ["linear", "exp", "log", "scurve"];
var RELEASES = ["hold", "base", "original"];
var INPUT_TYPES = ["cc", "chanpressure", "polypressure", "pitchbend", "none"];
var SLOTS = 4;
var CHROMATIC_LO = 12, CHROMATIC_HI = 59;   // manual 8.6: notes 12-59 play the active track chromatically
var SMOOTH_STEP_MS = 10;                    // smoothing is defined per 10 ms step, whatever the tick rate
var AUTO_NOTE = -1;                         // triggerNote -1 = the assigned instrument's own track note (0-11)

var PARAMS = {};   // every target's parameters by id (ids are unique across targets)
(function () {
    var all = DB.params.concat(DTHING.params);
    for (var i = 0; i < all.length; i++) PARAMS[all[i].id] = all[i];
})();

// ------------------------------------------------------------------ preset defaults and validation

function defaultSlot(source, dest) {
    return { enabled: !!(source && dest), source: source || "off", dest: dest || "", min: 0, max: 127, gain: 1,
        offset: 0, curve: "linear", invert: false, smoothing: 0, channel: 0, release: "hold", base: 64, original: null };
}

/** Rytm: pressure/radius/velocity on the filter and decay. D-Thing: none, so a fresh BOP mode only plays steps and
 *  never moves Length/Pattern/Clock until a slot is set up. */
function defaultMods(target) {
    if (target.id === "dthing") return [defaultSlot(), defaultSlot(), defaultSlot(), defaultSlot()];
    return [defaultSlot("pressure", "filter.cutoff"), defaultSlot("radius", "filter.resonance"),
        defaultSlot("velocity", "amp.decay"), defaultSlot()];
}

function defaultInstrument(target, index) { return { id: target.instruments[index], machine: "" }; }

/** Quadrant q listens on channel q+1 (the BopPad Editor's template) to any note. */
function defaultQuadrant(target, q) {
    return { id: QUADRANTS[q], channel: q + 1, note: -1, instrument: target.quadInstruments[q], triggerMode: "normal",
        triggerNote: AUTO_NOTE, chromaticNote: 36, mods: defaultMods(target) };
}

function defaultInput() {
    return { pressure: { type: "cc", cc: 20 }, radius: { type: "cc", cc: 21 },
        initialRadius: { type: "cc", cc: 22 }, relativeRadius: { type: "cc", cc: 23 },
        acceptChannelPressure: true, acceptPolyPressure: true };
}

/** A complete preset with the documented defaults (docs/RESEARCH.md: AUTO 14, FX 13, tracks 1-12). On the D-Thing
 *  target autoChannel is the unit's channel (1).
 *  @param {string} [targetId]  rytm (default) | dthing
 *  @return {object} preset */
function defaultPreset(targetId) {
    var target = TARGETS[targetId] || TARGETS.rytm, instruments = [], quadrants = [];
    for (var i = 0; i < target.instruments.length; i++) instruments.push(defaultInstrument(target, i));
    for (var q = 0; q < QUADRANTS.length; q++) quadrants.push(defaultQuadrant(target, q));
    return { format: PRESET_FORMAT, version: PRESET_VERSION, target: target.id, name: "Default", selected: 0,
        global: { outputMode: "direct", autoChannel: target.id === "dthing" ? 1 : 14, fxChannel: 13, perfChannel: 15,
            trackChannels: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12],
            normalTriggerChannel: "auto", chromaticChannel: "auto", input: defaultInput() },
        instruments: instruments, quadrants: quadrants };
}

function isNum(v) { return typeof v === "number" && isFinite(v); }
function clamp(v, lo, hi) { return v < lo ? lo : (v > hi ? hi : v); }
function oneOf(v, list) { return list.indexOf(v) >= 0; }

function readInt(src, key, lo, hi, dflt, errors, where) {
    if (src[key] === undefined) return dflt;
    var v = src[key];
    if (!isNum(v) || Math.round(v) !== v || v < lo || v > hi) {
        errors.push(where + key + " must be an integer " + lo + "-" + hi);
        return dflt;
    }
    return v;
}

function readNum(src, key, lo, hi, dflt, errors, where) {
    if (src[key] === undefined) return dflt;
    if (!isNum(src[key]) || src[key] < lo || src[key] > hi) {
        errors.push(where + key + " must be a number " + lo + "-" + hi);
        return dflt;
    }
    return src[key];
}

function readEnum(src, key, list, dflt, errors, where) {
    if (src[key] === undefined) return dflt;
    if (!oneOf(src[key], list)) { errors.push(where + key + " must be one of " + list.join("/")); return dflt; }
    return src[key];
}

function validateSlot(target, raw, errors, where) {
    var d = defaultSlot(), s = {};
    if (typeof raw !== "object" || raw === null) { errors.push(where + "is not an object"); return d; }
    s.enabled = raw.enabled === undefined ? d.enabled : !!raw.enabled;
    s.source = readEnum(raw, "source", SOURCES, d.source, errors, where);
    s.dest = d.dest;
    if (raw.dest !== undefined && raw.dest !== "") {
        if (inTarget(target, raw.dest)) s.dest = raw.dest;
        else errors.push(where + "dest '" + raw.dest + "' is not in the " + target.label + " parameter database");
    }
    var top = s.dest ? PARAMS[s.dest].range[1] : 127;
    s.min = readInt(raw, "min", 0, 16383, d.min, errors, where);
    s.max = readInt(raw, "max", 0, 16383, Math.min(d.max, top), errors, where);
    s.gain = readNum(raw, "gain", 0, 4, d.gain, errors, where);
    s.offset = readNum(raw, "offset", -1, 1, d.offset, errors, where);
    s.curve = readEnum(raw, "curve", CURVES, d.curve, errors, where);
    s.invert = !!raw.invert;
    s.smoothing = readNum(raw, "smoothing", 0, 0.99, d.smoothing, errors, where);
    s.channel = readInt(raw, "channel", 0, 16, d.channel, errors, where);
    s.release = readEnum(raw, "release", RELEASES, d.release, errors, where);
    s.base = readInt(raw, "base", 0, 16383, d.base, errors, where);
    s.original = (raw.original === null || raw.original === undefined) ? null
        : readInt(raw, "original", 0, 16383, null, errors, where);
    if (s.dest && PARAMS[s.dest].encoding.type === "band") {
        // a few named options (D-Thing): a 0-127 range left over from another destination would pin most of the
        // source's travel on the last option, so the window is pulled inside the options
        s.min = Math.min(s.min, top); s.max = Math.min(s.max, top); s.base = Math.min(s.base, top);
    }
    if (!s.dest || s.source === "off") s.enabled = false;
    return s;
}

function validateMods(target, raw, dflt, errors, where) {
    var mods = [];
    for (var s = 0; s < SLOTS; s++) {
        var rs = raw instanceof Array ? raw[s] : undefined;
        mods.push(rs === undefined ? dflt[s] : validateSlot(target, rs, errors, where + "mods." + (s + 1) + "."));
    }
    return mods;
}

function validateInputSource(raw, dflt, errors, where) {
    if (raw === undefined) return dflt;
    if (typeof raw !== "object" || raw === null) { errors.push(where + "is not an object"); return dflt; }
    var type = readEnum(raw, "type", INPUT_TYPES, dflt.type, errors, where);
    var out = { type: type };
    if (type === "cc") out.cc = readInt(raw, "cc", 0, 127, dflt.cc === undefined ? 20 : dflt.cc, errors, where);
    return out;
}

function validateInstrument(target, raw, index, errors) {
    var inst = defaultInstrument(target, index), where = "instruments." + inst.id + ".";
    if (typeof raw !== "object" || raw === null) { errors.push(where + "is not an object"); return inst; }
    if (raw.id !== undefined && raw.id !== inst.id) errors.push(where + "id '" + raw.id + "' is out of order");
    if (raw.machine) {
        if ((target.db.trackMachines[inst.id] || []).indexOf(raw.machine) >= 0) inst.machine = raw.machine;
        else errors.push(where + "machine '" + raw.machine + "' cannot load on " + inst.id);
    }
    return inst;
}

function validateQuadrant(target, raw, q, errors) {
    var d = defaultQuadrant(target, q), where = "quadrants." + QUADRANTS[q] + ".";
    if (typeof raw !== "object" || raw === null) { errors.push(where + "is not an object"); return d; }
    return { id: QUADRANTS[q],
        channel: readInt(raw, "channel", 1, 16, d.channel, errors, where),
        note: readInt(raw, "note", -1, 127, d.note, errors, where),
        instrument: readInt(raw, "instrument", 0, target.instruments.length - 1, d.instrument, errors, where),
        triggerMode: readEnum(raw, "triggerMode", target.chromatic ? ["normal", "chromatic"] : ["normal"], d.triggerMode,
            errors, where),
        triggerNote: readInt(raw, "triggerNote", AUTO_NOTE, 127, d.triggerNote, errors, where),
        chromaticNote: readInt(raw, "chromaticNote", CHROMATIC_LO, CHROMATIC_HI, d.chromaticNote, errors, where),
        mods: validateMods(target, raw.mods, d.mods, errors, where) };
}

/** Version 1 kept trigger notes and modulations per instrument: quadrant A takes the selected instrument's, the others
 *  keep their defaults but adopt the v1 settings of the instrument they are assigned to. */
function migrateV1(raw) {
    var v2 = clone(raw), insts = raw.instruments instanceof Array ? raw.instruments : [];
    var quads = [];
    for (var q = 0; q < QUADRANTS.length; q++) {
        var d = defaultQuadrant(TARGETS.rytm, q);
        if (q === 0 && isNum(raw.selected) && raw.selected >= 0 && raw.selected < 12) d.instrument = raw.selected;
        var old = insts[d.instrument];
        if (old && typeof old === "object") {
            if (old.triggerMode !== undefined) d.triggerMode = old.triggerMode;
            if (old.chromaticNote !== undefined) d.chromaticNote = old.chromaticNote;
            if (isNum(old.triggerNote) && old.triggerNote !== d.instrument) d.triggerNote = old.triggerNote;
            if (old.mods !== undefined) d.mods = old.mods;
        }
        quads.push(d);
    }
    v2.version = 2;
    v2.selected = 0;
    v2.quadrants = quads;
    return v2;
}

/** Checks an imported or recalled preset and fills every missing field with its default. Unknown fields are dropped;
 *  version 1 presets are migrated; a preset without `target` (versions 1-2) plays the Rytm.
 *  @param {object} raw  parsed JSON
 *  @return {{ok: boolean, preset: object, errors: string[]}} ok is false only when raw is not an AVO BOP preset */
function validatePreset(raw) {
    var errors = [], p = defaultPreset();
    if (typeof raw !== "object" || raw === null || raw.format !== PRESET_FORMAT) {
        return { ok: false, preset: p, errors: ["not an AVO BOP preset (format must be '" + PRESET_FORMAT + "')"] };
    }
    if (!isNum(raw.version) || raw.version > PRESET_VERSION) {
        return { ok: false, preset: p, errors: ["preset version " + raw.version + " is newer than this AVO BOP (" + PRESET_VERSION + ")"] };
    }
    if (raw.target !== undefined && !TARGETS.hasOwnProperty(raw.target)) {
        return { ok: false, preset: p, errors: ["unknown target '" + raw.target + "' (rytm or dthing)"] };
    }
    var target = TARGETS[raw.target || "rytm"];
    p = defaultPreset(target.id);
    if (raw.version < 2) raw = migrateV1(raw);
    if (typeof raw.name === "string" && raw.name.length) p.name = raw.name.substring(0, 32);
    p.selected = readInt(raw, "selected", 0, 3, 0, errors, "");
    var g = raw.global || {}, pg = p.global;
    pg.outputMode = readEnum(g, "outputMode", ["direct", "split"], pg.outputMode, errors, "global.");
    pg.autoChannel = readInt(g, "autoChannel", 1, 16, pg.autoChannel, errors, "global.");
    pg.fxChannel = readInt(g, "fxChannel", 0, 16, pg.fxChannel, errors, "global.");
    pg.perfChannel = readInt(g, "perfChannel", 0, 16, pg.perfChannel, errors, "global.");
    pg.normalTriggerChannel = readEnum(g, "normalTriggerChannel", ["auto", "track"], pg.normalTriggerChannel, errors, "global.");
    pg.chromaticChannel = readEnum(g, "chromaticChannel", ["auto", "track"], pg.chromaticChannel, errors, "global.");
    if (g.trackChannels !== undefined) {
        if (!(g.trackChannels instanceof Array) || g.trackChannels.length !== 12) errors.push("global.trackChannels must list 12 channels");
        else for (var t = 0; t < 12; t++) pg.trackChannels[t] = readInt(g.trackChannels, t, 0, 16, pg.trackChannels[t], errors, "global.trackChannels.");
    }
    var gi = g.input || {}, pi = pg.input;
    var names = ["pressure", "radius", "initialRadius", "relativeRadius"];
    for (var n = 0; n < names.length; n++) pi[names[n]] = validateInputSource(gi[names[n]], pi[names[n]], errors, "global.input." + names[n] + ".");
    if (gi.acceptChannelPressure !== undefined) pi.acceptChannelPressure = !!gi.acceptChannelPressure;
    if (gi.acceptPolyPressure !== undefined) pi.acceptPolyPressure = !!gi.acceptPolyPressure;
    var count = target.instruments.length;
    if (raw.instruments !== undefined) {
        if (!(raw.instruments instanceof Array) || raw.instruments.length !== count) errors.push("instruments must list " + count + " entries");
        else for (var i = 0; i < count; i++) p.instruments[i] = validateInstrument(target, raw.instruments[i], i, errors);
    }
    if (raw.quadrants !== undefined) {
        if (!(raw.quadrants instanceof Array) || raw.quadrants.length !== 4) errors.push("quadrants must list 4 entries (A-D)");
        else for (var q = 0; q < 4; q++) p.quadrants[q] = validateQuadrant(target, raw.quadrants[q], q, errors);
    }
    return { ok: true, preset: p, errors: errors };
}

// ------------------------------------------------------------------ runtime state

function defaultMacro() { return { on: true, depth: 1, lo: 0, hi: 1 }; }

/** Runtime state around a preset: held notes, source values per quadrant, smoothing, last value sent per destination.
 *  @param {object} preset  a validated preset
 *  @return {object} state */
function createState(preset) {
    var macros = [];
    for (var s = 0; s < SLOTS; s++) macros.push(defaultMacro());
    return { preset: preset, macros: macros, active: {}, outRefs: {}, heldPerQuad: [0, 0, 0, 0],
        sources: [freshSources(), freshSources(), freshSources(), freshSources()], smooth: {}, lastSent: {} };
}

function freshSources() {
    return { velocity: 0, pressure: 0, radius: 0, initialRadius: 0, relativeRadius: 0.5,
        haveInitialRadius: false, haveRelativeRadius: false };
}

/** The channel an instrument's messages for a parameter scope go to; 0 = channel OFF (nothing is sent). */
function scopeChannel(preset, instIndex, scope) {
    var g = preset.global;
    if (scope === "fx") return g.fxChannel;
    if (scope === "perf") return g.perfChannel;
    if (scope === "unit") return g.autoChannel;   // a one-channel unit (D-Thing)
    return g.trackChannels[instIndex];
}

/** The normal trigger note a quadrant sends: its own, or (AUTO_NOTE) its instrument's note on the target (Rytm track
 *  note 0-11, D-Thing step note C D E F G A Bb B). */
function normalNote(preset, quad) {
    return quad.triggerNote === AUTO_NOTE ? targetOf(preset).notes[quad.instrument] : quad.triggerNote;
}

/** Outgoing note and channel for a quadrant's trigger (Rytm manual 8.6 / C.8; the D-Thing has one channel).
 *  @return {{ch: number, note: number}} ch 0 = the chosen channel is OFF */
function triggerTarget(preset, q) {
    var quad = preset.quadrants[q], g = preset.global, trackCh = g.trackChannels[quad.instrument];
    if (!targetOf(preset).chromatic) return { ch: g.autoChannel, note: normalNote(preset, quad) };
    if (quad.triggerMode === "chromatic") {
        return { ch: g.chromaticChannel === "auto" ? g.autoChannel : trackCh, note: quad.chromaticNote };
    }
    return { ch: g.normalTriggerChannel === "auto" ? g.autoChannel : trackCh, note: normalNote(preset, quad) };
}

// ------------------------------------------------------------------ modulation chain

function applyCurve(x, curve) {
    if (curve === "exp") return x * x;
    if (curve === "log") return Math.sqrt(x);
    if (curve === "scurve") return x * x * (3 - 2 * x);
    return x;
}

/** Source value (0-1) -> parameter value: invert, curve, gain/offset, macro depth and window, then min..max.
 *  @param {object} slot   modulation slot
 *  @param {object} macro  the slot's performance macro {on, depth, lo, hi}
 *  @param {number} x      source value 0-1
 *  @return {number} integer parameter value inside min..max */
function shapeValue(slot, macro, x) {
    var v = clamp(x, 0, 1);
    if (slot.invert) v = 1 - v;
    v = applyCurve(v, slot.curve);
    v = clamp(v * slot.gain + slot.offset, 0, 1);
    v = v * macro.depth;
    v = macro.lo + v * (macro.hi - macro.lo);
    return Math.round(slot.min + v * (slot.max - slot.min));
}

/** Destination of a slot for a quadrant: parameter, channel, encoding (machine-aware for synth slots), all taken
 *  from the instrument the quadrant is assigned to.
 *  @return {object|null} null when the parameter is unknown */
function resolveDest(preset, q, slot) {
    var p = PARAMS[slot.dest];
    if (!p) return null;
    var instIndex = preset.quadrants[q].instrument, inst = preset.instruments[instIndex];
    var ch = slot.channel > 0 ? slot.channel : scopeChannel(preset, instIndex, p.scope);
    var enc = p.encoding, label = p.name, range = p.range;
    if (p.machines && inst.machine) {
        var m = p.machines[inst.machine];
        if (m) {
            label = m.label + " (" + p.name + ")";
            if (m.fine) { enc = { type: "nrpn14", nrpn: enc.nrpn }; range = [0, 16383]; }
        } else label = p.name + " (unused on " + inst.machine + ")";
    }
    return { param: p, ch: ch, encoding: enc, label: label, range: range };
}

/** Wire bytes for one value. cc: 3 bytes; cc14: MSB then LSB CC; nrpn14: CC 99/98/6/38; band: option n as CC n*step.
 *  @param {number} ch  1-16
 *  @return {number[]} */
function encodeValue(encoding, ch, value) {
    var status = 0xB0 + ch - 1;
    if (encoding.type === "band") return [status, encoding.cc, clamp(value * encoding.step, 0, 127)];
    if (encoding.type === "cc14") return [status, encoding.cc, (value >> 7) & 127, status, encoding.ccLsb, value & 127];
    if (encoding.type === "nrpn14") {
        return [status, 99, encoding.nrpn[0], status, 98, encoding.nrpn[1], status, 6, (value >> 7) & 127, status, 38, value & 127];
    }
    return [status, encoding.cc, clamp(value, 0, 127)];
}

function sendKey(dest) { return dest.ch + ":" + dest.param.id; }

function emitValue(state, out, dest, value, q, s) {
    if (dest.ch < 1) return;            // channel OFF on the Rytm: the message would be ignored, so it is not sent
    var v = clamp(value, dest.range[0], dest.range[1]);
    var key = sendKey(dest);
    if (state.lastSent[key] === v) return;   // no repeated values: keeps the MIDI stream thin
    state.lastSent[key] = v;
    out.push({ ch: dest.ch, bytes: encodeValue(dest.encoding, dest.ch, v), dest: dest.param.id, value: v, quad: q, slot: s });
}

function slotKey(q, s) { return q + ":" + s; }

/** Evaluates every enabled slot of a quadrant whose source is in `which` (an object of source names). */
function evaluateSlots(state, out, q, which) {
    var quad = state.preset.quadrants[q], srcs = state.sources[q];
    for (var s = 0; s < SLOTS; s++) {
        var slot = quad.mods[s], macro = state.macros[s];
        if (!slot.enabled || !macro.on || !which[slot.source]) continue;
        var dest = resolveDest(state.preset, q, slot);
        if (!dest) continue;
        var target = shapeValue(slot, macro, srcs[slot.source]);
        if (slot.smoothing > 0) {
            var sm = state.smooth[slotKey(q, s)];
            if (!sm) { state.smooth[slotKey(q, s)] = { y: target, target: target, quad: q, slot: s }; }
            else { sm.target = target; continue; }   // tick() glides towards it
        }
        emitValue(state, out, dest, target, q, s);
    }
}

/** Advances smoothing by dtMs and emits the values that changed.
 *  @return {object[]} outgoing messages */
function tick(state, dtMs) {
    var out = [];
    for (var key in state.smooth) {
        if (!state.smooth.hasOwnProperty(key)) continue;
        var sm = state.smooth[key], slot = state.preset.quadrants[sm.quad].mods[sm.slot];
        var k = 1 - Math.pow(slot.smoothing, dtMs / SMOOTH_STEP_MS);
        sm.y += (sm.target - sm.y) * k;
        if (Math.abs(sm.target - sm.y) < 0.5) sm.y = sm.target;
        var dest = resolveDest(state.preset, sm.quad, slot);
        if (dest) emitValue(state, out, dest, Math.round(sm.y), sm.quad, sm.slot);
    }
    return out;
}

function releaseQuadrant(state, out, q) {
    var quad = state.preset.quadrants[q];
    for (var s = 0; s < SLOTS; s++) {
        var slot = quad.mods[s];
        delete state.smooth[slotKey(q, s)];
        if (!slot.enabled || slot.release === "hold") continue;
        var value = slot.release === "base" ? slot.base : slot.original;
        if (value === null) continue;   // "original" unknown: nothing trustworthy to return to, so hold
        var dest = resolveDest(state.preset, q, slot);
        if (dest) emitValue(state, out, dest, value, q, s);
    }
}

// ------------------------------------------------------------------ input

/** The quadrant a note belongs to: same channel, and same note when the quadrant has a note filter. -1 = none. */
function quadrantForNote(preset, ch, note) {
    for (var q = 0; q < 4; q++) {
        var quad = preset.quadrants[q];
        if (quad.channel === ch && (quad.note < 0 || quad.note === note)) return q;
    }
    return -1;
}

/** The quadrant an expression message belongs to: the first one on its channel. -1 = none. */
function quadrantForChannel(preset, ch) {
    for (var q = 0; q < 4; q++) if (preset.quadrants[q].channel === ch) return q;
    return -1;
}

/** Which source an incoming non-note message carries under the input profile, with its value 0-1. */
function classifyExpression(input, status, d1, d2) {
    var kind = status & 0xF0, names = ["pressure", "radius", "initialRadius", "relativeRadius"], found = [];
    for (var i = 0; i < names.length; i++) {
        var spec = input[names[i]];
        if (spec.type === "cc" && kind === 0xB0 && d1 === spec.cc) found.push({ source: names[i], value: d2 / 127 });
        else if (spec.type === "chanpressure" && kind === 0xD0) found.push({ source: names[i], value: d1 / 127 });
        else if (spec.type === "polypressure" && kind === 0xA0) found.push({ source: names[i], value: d2 / 127 });
        else if (spec.type === "pitchbend" && kind === 0xE0) found.push({ source: names[i], value: ((d2 << 7) | d1) / 16383 });
    }
    if (!found.length && kind === 0xD0 && input.acceptChannelPressure) found.push({ source: "pressure", value: d1 / 127 });
    if (!found.length && kind === 0xA0 && input.acceptPolyPressure) found.push({ source: "pressure", value: d2 / 127 });
    return found;
}

function noteOn(state, out, q, ch, note, vel) {
    var key = ch + ":" + note;
    if (state.active[key]) noteOff(state, out, ch, note);   // a re-strike before the release: close the old one first
    var target = triggerTarget(state.preset, q), srcs = state.sources[q];
    srcs.velocity = vel / 127;
    if (!srcs.haveInitialRadius) srcs.initialRadius = srcs.radius;
    state.heldPerQuad[q]++;
    // velocity and initial-radius modulations land before the trig, so the hit already carries them
    evaluateSlots(state, out, q, { velocity: true, initialRadius: true });
    state.active[key] = { quad: q, ch: target.ch, note: target.note };
    if (target.ch < 1) return;
    var outKey = target.ch + ":" + target.note;
    state.outRefs[outKey] = (state.outRefs[outKey] || 0) + 1;
    out.push({ ch: target.ch, bytes: [0x90 + target.ch - 1, target.note, vel], note: target.note, quad: q });
}

function noteOff(state, out, ch, note) {
    var key = ch + ":" + note, held = state.active[key];
    if (!held) return;                    // a note-off for a note we never started (or already closed)
    delete state.active[key];
    if (held.ch >= 1) {
        var outKey = held.ch + ":" + held.note;
        state.outRefs[outKey]--;
        if (state.outRefs[outKey] <= 0) {   // two quadrants on the same Rytm note: release only when both let go
            delete state.outRefs[outKey];
            out.push({ ch: held.ch, bytes: [0x80 + held.ch - 1, held.note, 0], note: held.note, quad: held.quad });
        }
    }
    state.heldPerQuad[held.quad]--;
    if (state.heldPerQuad[held.quad] <= 0) {
        state.heldPerQuad[held.quad] = 0;
        var srcs = state.sources[held.quad];
        srcs.haveInitialRadius = false;
        srcs.haveRelativeRadius = false;
        releaseQuadrant(state, out, held.quad);
    }
}

function expression(state, out, q, found) {
    var srcs = state.sources[q], which = {};
    for (var i = 0; i < found.length; i++) {
        srcs[found[i].source] = found[i].value;
        which[found[i].source] = true;
        if (found[i].source === "initialRadius") srcs.haveInitialRadius = true;
        if (found[i].source === "relativeRadius") srcs.haveRelativeRadius = true;
    }
    if (which.radius && !srcs.haveRelativeRadius) {   // derived when the pad does not send its own: 0.5 = strike point
        srcs.relativeRadius = clamp(0.5 + (srcs.radius - srcs.initialRadius) / 2, 0, 1);
        which.relativeRadius = true;
    }
    evaluateSlots(state, out, q, which);
}

/** Translates one incoming MIDI message (BopPad or a clip replaying one). The message's channel (and note, for
 *  quadrants with a note filter) picks the quadrant; messages no quadrant claims are ignored.
 *  @param {number[]} bytes  a complete channel message
 *  @return {{quad: number, out: object[]}} quad -1 = not claimed; out = outgoing messages {ch, bytes, …} */
function routeInput(state, bytes) {
    var out = [];
    if (!bytes || bytes.length < 2) return { quad: -1, out: out };
    var status = bytes[0], kind = status & 0xF0, ch = (status & 0x0F) + 1;
    if (kind < 0x80 || kind === 0xF0) return { quad: -1, out: out };
    var d1 = bytes[1], d2 = bytes.length > 2 ? bytes[2] : 0, q;
    if (kind === 0x90 && d2 > 0) {
        q = quadrantForNote(state.preset, ch, d1);
        if (q >= 0) noteOn(state, out, q, ch, d1, d2);
    } else if (kind === 0x80 || kind === 0x90) {
        q = state.active[ch + ":" + d1] ? state.active[ch + ":" + d1].quad : quadrantForNote(state.preset, ch, d1);
        noteOff(state, out, ch, d1);
    } else if (kind === 0xC0) {
        q = -1;   // program/bank changes the BopPad sends on preset load would switch Rytm patterns
    } else {
        q = quadrantForChannel(state.preset, ch);
        if (q >= 0) expression(state, out, q, classifyExpression(state.preset.global.input, status, d1, d2));
    }
    return { quad: q, out: out };
}

/** routeInput without the quadrant: the outgoing messages only. */
function handleInput(state, bytes) { return routeInput(state, bytes).out; }

/** Note-offs for everything still sounding (device off, preset change, panic).
 *  @return {object[]} outgoing messages */
function allNotesOff(state) {
    var out = [];
    for (var key in state.outRefs) {
        if (!state.outRefs.hasOwnProperty(key)) continue;
        var parts = key.split(":"), ch = +parts[0], note = +parts[1];
        out.push({ ch: ch, bytes: [0x80 + ch - 1, note, 0], note: note });
    }
    state.active = {}; state.outRefs = {}; state.smooth = {};
    state.heldPerQuad = [0, 0, 0, 0];
    return out;
}

/** Chooses the quadrant the UI edits. Playing is not affected: every quadrant always plays its own mapping.
 *  @return {boolean} true when the selection changed */
function selectQuadrant(state, q) {
    if (!isNum(q) || q < 0 || q > 3 || state.preset.selected === q) return false;
    state.preset.selected = q;
    return true;
}

/** Assigns an instrument (Rytm track, D-Thing step) to a quadrant. Notes already held end where they started.
 *  @return {boolean} true when the assignment changed */
function assignInstrument(state, q, instIndex) {
    var count = targetOf(state.preset).instruments.length;
    if (!isNum(q) || q < 0 || q > 3 || !isNum(instIndex) || instIndex < 0 || instIndex >= count) return false;
    var quad = state.preset.quadrants[q];
    if (quad.instrument === instIndex) return false;
    quad.instrument = instIndex;
    delete state.smooth[slotKey(q, 0)]; delete state.smooth[slotKey(q, 1)];
    delete state.smooth[slotKey(q, 2)]; delete state.smooth[slotKey(q, 3)];
    return true;
}

/** Replaces the preset (import, recall); sounding notes are closed first.
 *  @return {object[]} the note-offs to send */
function loadPreset(state, preset) {
    var out = allNotesOff(state);
    state.preset = preset;
    state.lastSent = {};
    return out;
}

// ------------------------------------------------------------------ MIDI bytes and edits

function dataLength(status) {
    var kind = status & 0xF0;
    return (kind === 0xC0 || kind === 0xD0) ? 1 : 2;
}

/** Assembles complete channel messages from single bytes ([midiin] output), with running status. Realtime bytes
 *  pass without breaking a message; SysEx and system common messages are skipped.
 *  @return {{feed: function(number): (number[]|null)}} */
function createParser() {
    var status = 0, data = [], inSysex = false;
    return { feed: function (b) {
        if (b >= 0xF8) return null;
        if (b === 0xF0) { inSysex = true; status = 0; return null; }
        if (b === 0xF7) { inSysex = false; return null; }
        if (b >= 0xF1) { status = 0; return null; }
        if (b >= 0x80) { inSysex = false; status = b; data = []; return null; }
        if (inSysex || !status) return null;
        data.push(b);
        if (data.length < dataLength(status)) return null;
        var msg = [status].concat(data);
        data = [];
        return msg;
    } };
}

function clone(obj) { return JSON.parse(JSON.stringify(obj)); }

/** Sets one preset field by dotted path ("quadrants.0.mods.1.dest") and re-validates the whole preset, so both UIs
 *  share one set of rules. Nothing changes when the result would not validate.
 *  @param {function} [validate]  the target's validator (validatePreset when omitted; syntrx.js has its own)
 *  @return {{ok: boolean, preset: object, errors: string[]}} */
function applyEdit(preset, path, value, validate) {
    var draft = clone(preset), keys = String(path).split("."), node = draft;
    for (var i = 0; i < keys.length - 1; i++) {
        node = node[keys[i]];
        if (node === undefined || node === null || typeof node !== "object") return { ok: false, preset: preset, errors: ["no field " + path] };
    }
    var last = keys[keys.length - 1];
    if (!(last in node)) return { ok: false, preset: preset, errors: ["no field " + path] };
    node[last] = value;
    var res = (validate || validatePreset)(draft);
    if (!res.ok || res.errors.length) return { ok: false, preset: preset, errors: res.errors };
    return res;
}

// ------------------------------------------------------------------ labels for the UIs

var NOTE_NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"];

/** Elektron naming: note 0 = C0 (manual 8.6). */
function noteName(n) { return NOTE_NAMES[n % 12] + Math.floor(n / 12); }

/** One-line description of a quadrant's slot for the panel ("Pressure > Filter Cutoff"). */
function slotSummary(preset, q, s) {
    var slot = preset.quadrants[q].mods[s];
    if (!slot.dest || slot.source === "off") return "Off";
    var dest = resolveDest(preset, q, slot);
    return SOURCE_LABELS[slot.source] + " > " + (dest ? dest.label : slot.dest);
}

/** Destinations usable for a quadrant's instrument, in database order, optionally filtered by a search string. */
function destinations(preset, q, query) {
    var lc = (query || "").toLowerCase(), list = [];
    var machine = preset.instruments[preset.quadrants[q].instrument].machine, params = targetOf(preset).db.params;
    for (var i = 0; i < params.length; i++) {
        var p = params[i], label = p.name;
        if (p.machines && machine) {
            if (!p.machines[machine]) continue;   // slot unused by the loaded machine
            label = p.machines[machine].label + " (" + p.name + ")";
        }
        var hay = (label + " " + p.category + " " + p.short).toLowerCase();
        if (!lc || hay.indexOf(lc) >= 0) list.push({ id: p.id, label: label, category: p.category });
    }
    return list;
}

if (typeof module !== "undefined") {
    module.exports = { DB: DB, DTHING: DTHING, TARGETS: TARGETS, targetOf: targetOf, PARAMS: PARAMS,
        INSTRUMENTS: INSTRUMENTS, QUADRANTS: QUADRANTS, SOURCES: SOURCES,
        SOURCE_LABELS: SOURCE_LABELS, CURVES: CURVES, RELEASES: RELEASES, SLOTS: SLOTS, AUTO_NOTE: AUTO_NOTE,
        CHROMATIC_LO: CHROMATIC_LO, CHROMATIC_HI: CHROMATIC_HI,
        defaultPreset: defaultPreset, validatePreset: validatePreset, createState: createState, handleInput: handleInput,
        routeInput: routeInput, tick: tick, allNotesOff: allNotesOff, selectQuadrant: selectQuadrant,
        assignInstrument: assignInstrument, loadPreset: loadPreset, triggerTarget: triggerTarget, normalNote: normalNote,
        shapeValue: shapeValue, resolveDest: resolveDest, encodeValue: encodeValue, noteName: noteName,
        slotSummary: slotSummary, destinations: destinations, defaultSlot: defaultSlot, createParser: createParser,
        applyEdit: applyEdit, clone: clone, scopeChannel: scopeChannel,
        // shared with syntrx.js (in Max the scripts are concatenated and see these directly)
        PRESET_FORMAT: PRESET_FORMAT, PRESET_VERSION: PRESET_VERSION, clamp: clamp, isNum: isNum, applyCurve: applyCurve,
        readInt: readInt, readNum: readNum, readEnum: readEnum, defaultInput: defaultInput, defaultMacro: defaultMacro,
        validateInputSource: validateInputSource, classifyExpression: classifyExpression,
        quadrantForNote: quadrantForNote, quadrantForChannel: quadrantForChannel };
}
