// AVO BOP mapping engine: every BopPad -> Analog Rytm rule as plain functions over a state object. No Max calls,
// so node runs it against shared/fixtures and the macOS app can reproduce it from docs/MAPPING.md.
// ES5 only (Max's classic js engine).

var DB = (typeof RYTM_DB !== "undefined") ? RYTM_DB : require("../../shared/params/rytm_params.json");

var PRESET_FORMAT = "avobop.preset";
var PRESET_VERSION = 1;
var INSTRUMENTS = ["BD", "SD", "RS", "CP", "BT", "LT", "MT", "HT", "CH", "OH", "CY", "CB"];
var SOURCES = ["off", "velocity", "pressure", "radius", "initialRadius", "relativeRadius"];
var SOURCE_LABELS = { off: "Off", velocity: "Velocity", pressure: "Pressure", radius: "Radius",
    initialRadius: "Init Radius", relativeRadius: "Rel Radius" };
var CURVES = ["linear", "exp", "log", "scurve"];
var RELEASES = ["hold", "base", "original"];
var INPUT_TYPES = ["cc", "chanpressure", "polypressure", "pitchbend", "none"];
var SLOTS = 4;
var CHROMATIC_LO = 12, CHROMATIC_HI = 59;   // manual 8.6: notes 12-59 play the active track chromatically
var SMOOTH_STEP_MS = 10;                    // smoothing is defined per 10 ms step, whatever the tick rate

var PARAMS = {};
(function () { for (var i = 0; i < DB.params.length; i++) PARAMS[DB.params[i].id] = DB.params[i]; })();

// ------------------------------------------------------------------ preset defaults and validation

function defaultSlot(source, dest) {
    return { enabled: !!(source && dest), source: source || "off", dest: dest || "", min: 0, max: 127, gain: 1,
        offset: 0, curve: "linear", invert: false, smoothing: 0, channel: 0, release: "hold", base: 64, original: null };
}

function defaultInstrument(index) {
    var mods = [defaultSlot("pressure", "filter.cutoff"), defaultSlot("radius", "filter.resonance"),
        defaultSlot("velocity", "amp.decay"), defaultSlot()];
    return { id: INSTRUMENTS[index], machine: "", triggerMode: "normal", triggerNote: index, chromaticNote: 36, mods: mods };
}

function defaultInput() {
    return { channels: [], pressure: { type: "cc", cc: 20 }, radius: { type: "cc", cc: 21 },
        initialRadius: { type: "cc", cc: 22 }, relativeRadius: { type: "cc", cc: 23 },
        acceptChannelPressure: true, acceptPolyPressure: true };
}

/** A complete preset with the documented defaults (docs/RESEARCH.md: AUTO 14, FX 13, tracks 1-12).
 *  @return {object} preset */
function defaultPreset() {
    var instruments = [];
    for (var i = 0; i < INSTRUMENTS.length; i++) instruments.push(defaultInstrument(i));
    return { format: PRESET_FORMAT, version: PRESET_VERSION, name: "Default", selected: 0,
        global: { outputMode: "direct", autoChannel: 14, fxChannel: 13, perfChannel: 15,
            trackChannels: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12],
            normalTriggerChannel: "auto", chromaticChannel: "auto", input: defaultInput() },
        instruments: instruments };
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

function validateSlot(raw, errors, where) {
    var d = defaultSlot(), s = {};
    if (typeof raw !== "object" || raw === null) { errors.push(where + "is not an object"); return d; }
    s.enabled = raw.enabled === undefined ? d.enabled : !!raw.enabled;
    s.source = readEnum(raw, "source", SOURCES, d.source, errors, where);
    s.dest = d.dest;
    if (raw.dest !== undefined && raw.dest !== "") {
        if (PARAMS[raw.dest]) s.dest = raw.dest;
        else errors.push(where + "dest '" + raw.dest + "' is not in the Rytm parameter database");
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
    if (!s.dest || s.source === "off") s.enabled = false;
    return s;
}

function validateInputSource(raw, dflt, errors, where) {
    if (raw === undefined) return dflt;
    if (typeof raw !== "object" || raw === null) { errors.push(where + "is not an object"); return dflt; }
    var type = readEnum(raw, "type", INPUT_TYPES, dflt.type, errors, where);
    var out = { type: type };
    if (type === "cc") out.cc = readInt(raw, "cc", 0, 127, dflt.cc === undefined ? 20 : dflt.cc, errors, where);
    return out;
}

/** Checks an imported or recalled preset and fills every missing field with its default. Unknown fields are dropped.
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
    if (typeof raw.name === "string" && raw.name.length) p.name = raw.name.substring(0, 32);
    p.selected = readInt(raw, "selected", 0, 11, 0, errors, "");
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
    if (gi.channels instanceof Array) {
        pi.channels = [];
        for (var c = 0; c < gi.channels.length; c++) {
            var ch = readInt(gi.channels, c, 1, 16, null, errors, "global.input.channels.");
            if (ch !== null && pi.channels.indexOf(ch) < 0) pi.channels.push(ch);
        }
    }
    var names = ["pressure", "radius", "initialRadius", "relativeRadius"];
    for (var n = 0; n < names.length; n++) pi[names[n]] = validateInputSource(gi[names[n]], pi[names[n]], errors, "global.input." + names[n] + ".");
    if (gi.acceptChannelPressure !== undefined) pi.acceptChannelPressure = !!gi.acceptChannelPressure;
    if (gi.acceptPolyPressure !== undefined) pi.acceptPolyPressure = !!gi.acceptPolyPressure;
    if (raw.instruments !== undefined) {
        if (!(raw.instruments instanceof Array) || raw.instruments.length !== 12) errors.push("instruments must list 12 entries");
        else for (var i = 0; i < 12; i++) p.instruments[i] = validateInstrument(raw.instruments[i], i, errors);
    }
    return { ok: true, preset: p, errors: errors };
}

function validateInstrument(raw, index, errors) {
    var d = defaultInstrument(index), where = "instruments." + INSTRUMENTS[index] + ".";
    if (typeof raw !== "object" || raw === null) { errors.push(where + "is not an object"); return d; }
    if (raw.id !== undefined && raw.id !== INSTRUMENTS[index]) errors.push(where + "id '" + raw.id + "' is out of order");
    var inst = { id: INSTRUMENTS[index] };
    inst.machine = "";
    if (raw.machine) {
        if (DB.trackMachines[inst.id].indexOf(raw.machine) >= 0) inst.machine = raw.machine;
        else errors.push(where + "machine '" + raw.machine + "' cannot load on the " + inst.id + " track");
    }
    inst.triggerMode = readEnum(raw, "triggerMode", ["normal", "chromatic"], d.triggerMode, errors, where);
    inst.triggerNote = readInt(raw, "triggerNote", 0, 127, d.triggerNote, errors, where);
    inst.chromaticNote = readInt(raw, "chromaticNote", CHROMATIC_LO, CHROMATIC_HI, d.chromaticNote, errors, where);
    inst.mods = [];
    for (var s = 0; s < SLOTS; s++) {
        var rs = raw.mods instanceof Array ? raw.mods[s] : undefined;
        inst.mods.push(rs === undefined ? d.mods[s] : validateSlot(rs, errors, where + "mods." + (s + 1) + "."));
    }
    return inst;
}

// ------------------------------------------------------------------ runtime state

function defaultMacro() { return { on: true, depth: 1, lo: 0, hi: 1 }; }

/** Runtime state around a preset: held notes, source values, smoothing and the last value sent per destination.
 *  @param {object} preset  a validated preset
 *  @return {object} state */
function createState(preset) {
    var macros = [];
    for (var s = 0; s < SLOTS; s++) macros.push(defaultMacro());
    return { preset: preset, macros: macros, active: {}, outRefs: {}, heldPerInst: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        sources: {}, lastInst: {}, smooth: {}, lastSent: {} };
}

function inputSources(state, ch) {
    var key = String(ch);
    if (!state.sources[key]) state.sources[key] = { velocity: 0, pressure: 0, radius: 0, initialRadius: 0, relativeRadius: 0.5,
        haveInitialRadius: false, haveRelativeRadius: false };
    return state.sources[key];
}

/** The channel an instrument's messages for a parameter scope go to; 0 = channel OFF (nothing is sent). */
function scopeChannel(preset, instIndex, scope) {
    var g = preset.global;
    if (scope === "fx") return g.fxChannel;
    if (scope === "perf") return g.perfChannel;
    return g.trackChannels[instIndex];
}

/** Outgoing note and channel for an instrument's trigger (manual 8.6 / C.8).
 *  @return {{ch: number, note: number}} ch 0 = the chosen channel is OFF */
function triggerTarget(preset, instIndex) {
    var inst = preset.instruments[instIndex], g = preset.global;
    if (inst.triggerMode === "chromatic") {
        return { ch: g.chromaticChannel === "auto" ? g.autoChannel : g.trackChannels[instIndex], note: inst.chromaticNote };
    }
    return { ch: g.normalTriggerChannel === "auto" ? g.autoChannel : g.trackChannels[instIndex], note: inst.triggerNote };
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

/** Destination of a slot for an instrument: parameter, channel, encoding (machine-aware for synth slots).
 *  @return {object|null} null when the parameter is unknown */
function resolveDest(preset, instIndex, slot) {
    var p = PARAMS[slot.dest];
    if (!p) return null;
    var inst = preset.instruments[instIndex];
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

/** Wire bytes for one value. cc: 3 bytes; cc14: MSB then LSB CC; nrpn14: CC 99/98/6/38.
 *  @param {number} ch  1-16
 *  @return {number[]} */
function encodeValue(encoding, ch, value) {
    var status = 0xB0 + ch - 1;
    if (encoding.type === "cc14") return [status, encoding.cc, (value >> 7) & 127, status, encoding.ccLsb, value & 127];
    if (encoding.type === "nrpn14") {
        return [status, 99, encoding.nrpn[0], status, 98, encoding.nrpn[1], status, 6, (value >> 7) & 127, status, 38, value & 127];
    }
    return [status, encoding.cc, clamp(value, 0, 127)];
}

function sendKey(dest) { return dest.ch + ":" + dest.param.id; }

function emitValue(state, out, dest, value) {
    if (dest.ch < 1) return;            // channel OFF on the Rytm: the message would be ignored, so it is not sent
    var v = clamp(value, dest.range[0], dest.range[1]);
    var key = sendKey(dest);
    if (state.lastSent[key] === v) return;   // no repeated values: keeps the MIDI stream thin
    state.lastSent[key] = v;
    out.push({ ch: dest.ch, bytes: encodeValue(dest.encoding, dest.ch, v), dest: dest.param.id, value: v });
}

function slotKey(instIndex, s) { return instIndex + ":" + s; }

/** Evaluates every enabled slot of an instrument whose source is in `which` (an object of source names). */
function evaluateSlots(state, out, instIndex, srcs, which) {
    var inst = state.preset.instruments[instIndex];
    for (var s = 0; s < SLOTS; s++) {
        var slot = inst.mods[s], macro = state.macros[s];
        if (!slot.enabled || !macro.on || !which[slot.source]) continue;
        var dest = resolveDest(state.preset, instIndex, slot);
        if (!dest) continue;
        var target = shapeValue(slot, macro, srcs[slot.source]);
        if (slot.smoothing > 0) {
            var sm = state.smooth[slotKey(instIndex, s)];
            if (!sm) { state.smooth[slotKey(instIndex, s)] = { y: target, target: target, inst: instIndex, slot: s }; }
            else { sm.target = target; continue; }   // tick() glides towards it
        }
        emitValue(state, out, dest, target);
    }
}

/** Advances smoothing by dtMs and emits the values that changed.
 *  @return {object[]} outgoing messages */
function tick(state, dtMs) {
    var out = [];
    for (var key in state.smooth) {
        if (!state.smooth.hasOwnProperty(key)) continue;
        var sm = state.smooth[key], slot = state.preset.instruments[sm.inst].mods[sm.slot];
        var k = 1 - Math.pow(slot.smoothing, dtMs / SMOOTH_STEP_MS);
        sm.y += (sm.target - sm.y) * k;
        if (Math.abs(sm.target - sm.y) < 0.5) sm.y = sm.target;
        var dest = resolveDest(state.preset, sm.inst, slot);
        if (dest) emitValue(state, out, dest, Math.round(sm.y));
    }
    return out;
}

function releaseInstrument(state, out, instIndex) {
    var inst = state.preset.instruments[instIndex];
    for (var s = 0; s < SLOTS; s++) {
        var slot = inst.mods[s];
        delete state.smooth[slotKey(instIndex, s)];
        if (!slot.enabled || slot.release === "hold") continue;
        var value = slot.release === "base" ? slot.base : slot.original;
        if (value === null) continue;   // "original" unknown: nothing trustworthy to return to, so hold
        var dest = resolveDest(state.preset, instIndex, slot);
        if (dest) emitValue(state, out, dest, value);
    }
}

// ------------------------------------------------------------------ input

function acceptsChannel(preset, ch) {
    var list = preset.global.input.channels;
    return list.length === 0 || list.indexOf(ch) >= 0;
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

function noteOn(state, out, ch, note, vel) {
    var p = state.preset, key = ch + ":" + note;
    if (state.active[key]) noteOff(state, out, ch, note);   // a re-strike before the release: close the old one first
    var instIndex = p.selected, target = triggerTarget(p, instIndex);
    var srcs = inputSources(state, ch);
    srcs.velocity = vel / 127;
    if (!srcs.haveInitialRadius) srcs.initialRadius = srcs.radius;
    state.lastInst[String(ch)] = instIndex;
    state.heldPerInst[instIndex]++;
    // velocity and initial-radius modulations land before the trig, so the hit already carries them
    evaluateSlots(state, out, instIndex, srcs, { velocity: true, initialRadius: true });
    state.active[key] = { inst: instIndex, ch: target.ch, note: target.note };
    if (target.ch < 1) return;
    var outKey = target.ch + ":" + target.note;
    state.outRefs[outKey] = (state.outRefs[outKey] || 0) + 1;
    out.push({ ch: target.ch, bytes: [0x90 + target.ch - 1, target.note, vel], note: target.note });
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
            out.push({ ch: held.ch, bytes: [0x80 + held.ch - 1, held.note, 0], note: held.note });
        }
    }
    state.heldPerInst[held.inst]--;
    if (state.heldPerInst[held.inst] <= 0) {
        state.heldPerInst[held.inst] = 0;
        var srcs = inputSources(state, ch);
        srcs.haveInitialRadius = false;
        srcs.haveRelativeRadius = false;
        releaseInstrument(state, out, held.inst);
    }
}

function expression(state, out, ch, found) {
    var srcs = inputSources(state, ch), which = {};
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
    var last = state.lastInst[String(ch)];
    var instIndex = (last !== undefined && state.heldPerInst[last] > 0) ? last : state.preset.selected;
    evaluateSlots(state, out, instIndex, srcs, which);
}

/** Translates one incoming MIDI message (BopPad or a clip replaying one).
 *  @param {number[]} bytes  a complete channel message
 *  @return {object[]} outgoing messages {ch, bytes, ...}; empty when the message is not part of the input profile */
function handleInput(state, bytes) {
    var out = [];
    if (!bytes || bytes.length < 2) return out;
    var status = bytes[0], kind = status & 0xF0, ch = (status & 0x0F) + 1;
    if (kind < 0x80 || kind === 0xF0 || !acceptsChannel(state.preset, ch)) return out;
    var d1 = bytes[1], d2 = bytes.length > 2 ? bytes[2] : 0;
    if (kind === 0x90 && d2 > 0) noteOn(state, out, ch, d1, d2);
    else if (kind === 0x80 || kind === 0x90) noteOff(state, out, ch, d1);
    else expression(state, out, ch, classifyExpression(state.preset.global.input, status, d1, d2));
    return out;   // program/bank changes the BopPad sends on preset load never reach the Rytm (they would switch patterns)
}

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
    state.heldPerInst = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    return out;
}

/** Selects the instrument the BopPad plays next. Held notes keep their own instrument until released.
 *  @return {boolean} true when the selection changed */
function selectInstrument(state, index) {
    if (!isNum(index) || index < 0 || index > 11 || state.preset.selected === index) return false;
    state.preset.selected = index;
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

/** Sets one preset field by dotted path ("instruments.0.mods.1.dest") and re-validates the whole preset, so both UIs
 *  share one set of rules. Nothing changes when the result would not validate.
 *  @return {{ok: boolean, preset: object, errors: string[]}} */
function applyEdit(preset, path, value) {
    var draft = clone(preset), keys = String(path).split("."), node = draft;
    for (var i = 0; i < keys.length - 1; i++) {
        node = node[keys[i]];
        if (node === undefined || node === null || typeof node !== "object") return { ok: false, preset: preset, errors: ["no field " + path] };
    }
    var last = keys[keys.length - 1];
    if (!(last in node)) return { ok: false, preset: preset, errors: ["no field " + path] };
    node[last] = value;
    var res = validatePreset(draft);
    if (!res.ok || res.errors.length) return { ok: false, preset: preset, errors: res.errors };
    return res;
}

// ------------------------------------------------------------------ labels for the UIs

var NOTE_NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"];

/** Elektron naming: note 0 = C0 (manual 8.6). */
function noteName(n) { return NOTE_NAMES[n % 12] + Math.floor(n / 12); }

/** One-line description of a slot for the panel ("Pressure > Filter Cutoff"). */
function slotSummary(preset, instIndex, s) {
    var slot = preset.instruments[instIndex].mods[s];
    if (!slot.dest || slot.source === "off") return "Off";
    var dest = resolveDest(preset, instIndex, slot);
    return SOURCE_LABELS[slot.source] + " > " + (dest ? dest.label : slot.dest);
}

/** Destinations usable for an instrument, in database order, optionally filtered by a search string. */
function destinations(preset, instIndex, query) {
    var q = (query || "").toLowerCase(), list = [], machine = preset.instruments[instIndex].machine;
    for (var i = 0; i < DB.params.length; i++) {
        var p = DB.params[i], label = p.name;
        if (p.machines && machine) {
            if (!p.machines[machine]) continue;   // slot unused by the loaded machine
            label = p.machines[machine].label + " (" + p.name + ")";
        }
        var hay = (label + " " + p.category + " " + p.short).toLowerCase();
        if (!q || hay.indexOf(q) >= 0) list.push({ id: p.id, label: label, category: p.category });
    }
    return list;
}

if (typeof module !== "undefined") {
    module.exports = { DB: DB, PARAMS: PARAMS, INSTRUMENTS: INSTRUMENTS, SOURCES: SOURCES, SOURCE_LABELS: SOURCE_LABELS,
        CURVES: CURVES, RELEASES: RELEASES, SLOTS: SLOTS, CHROMATIC_LO: CHROMATIC_LO, CHROMATIC_HI: CHROMATIC_HI,
        defaultPreset: defaultPreset, validatePreset: validatePreset, createState: createState, handleInput: handleInput,
        tick: tick, allNotesOff: allNotesOff, selectInstrument: selectInstrument, loadPreset: loadPreset,
        triggerTarget: triggerTarget, shapeValue: shapeValue, resolveDest: resolveDest, encodeValue: encodeValue,
        noteName: noteName, slotSummary: slotSummary, destinations: destinations, defaultSlot: defaultSlot,
        createParser: createParser, applyEdit: applyEdit, clone: clone, scopeChannel: scopeChannel };
}
