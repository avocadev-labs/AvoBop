// syntrx.js — the SYNTRX II target: the BopPad's quadrants trigger the synth and move its joystick X / Y over MIDI CC.
// build_device.py appends it to core.js in the panel and editor scripts; in node it requires core.js. No Max calls, ES5.
// MIDI facts (docs/SYNTRX.md): firmware 1.05 receives notes + velocity, pitch bend, CC1, CC X / CC Y (settings
// defaults 70 / 71; value v offsets the joystick CV by (v - 64) * 512, so 64 = no offset), clock and program changes,
// and has no MIDI out. The joystick CCs only add to the joystick's CV: what it modulates is set by the matrix pins on
// rows 15 (Joystick Y) and 16 (Joystick X), which MIDI cannot reach — presets only suggest those pins.
//
// Each quadrant has four slots. A slot turns one source into a value on an axis through three processors:
//   envelope (attack / decay, started by the quadrant's hit) -> random offset -> invert, curve, macro, min..max
//   -> slew (separate rise / fall times) -> its contribution; on release: hold / center / base / timed return.
// Each axis combines the contributions of every active slot by its policy (last touch, maximum, sum, average) and
// sends a CC only when the integer value changes and at most once per rateMs.

if (typeof module !== "undefined") {   // in Max core.js is concatenated in front of this file
    var CORE = require("./core.js");
    var clamp = CORE.clamp, isNum = CORE.isNum, applyCurve = CORE.applyCurve, readInt = CORE.readInt,
        readNum = CORE.readNum, readEnum = CORE.readEnum, clone = CORE.clone, noteName = CORE.noteName,
        defaultInput = CORE.defaultInput, validateInputSource = CORE.validateInputSource,
        classifyExpression = CORE.classifyExpression, quadrantForNote = CORE.quadrantForNote,
        quadrantForChannel = CORE.quadrantForChannel, validatePreset = CORE.validatePreset, targetOf = CORE.targetOf,
        defaultMacro = CORE.defaultMacro, PRESET_FORMAT = CORE.PRESET_FORMAT, PRESET_VERSION = CORE.PRESET_VERSION,
        QUADRANTS = CORE.QUADRANTS, SOURCES = CORE.SOURCES, SOURCE_LABELS = CORE.SOURCE_LABELS, CURVES = CORE.CURVES,
        SLOTS = CORE.SLOTS, INSTRUMENTS = CORE.INSTRUMENTS, DTHING = CORE.DTHING;
}

var SYNTRX = "syntrx";
var SYNTRX_CC_X = 70, SYNTRX_CC_Y = 71;     // MIDI_RX_ANALYSIS: settings +0x0B / +0x0C defaults 0x46 / 0x47
var SYNTRX_CENTER = 64;                     // (v - 64) * 512: 64 leaves the joystick CV where the lever puts it
var DEVICES = ["rytm", "syntrx", "dthing"];
var DEVICE_LABELS = { rytm: "ANALOG RYTM", syntrx: "SYNTRX II", dthing: "D-THING" };
var XY_AXES = ["x", "y", "xy"];
var XY_AXIS_LABELS = { x: "X", y: "Y", xy: "X+Y" };
var XY_POLICIES = ["last", "max", "sum", "average"];
var XY_POLICY_LABELS = { last: "LAST", max: "MAX", sum: "SUM", average: "AVG" };
var XY_RETURNS = ["hold", "center", "base", "timed"];
var XY_RETURN_TAGS = { hold: "HOLD", center: "CTR", base: "BASE", timed: "TIMED" };
var XY_RETRIGGERS = ["restart", "legato"];
var XY_TIME_MAX = 10000;                    // ms, every time field
var XY_MAX_DT = 100;                        // a stalled scheduler never jumps the processors by more than this
var XY_SNAP = 0.25;                         // processors and smoothing settle once this close (CC units)
var MATRIX_SOURCES = ["Oscillator 1 pulse", "Oscillator 1 sine", "Oscillator 2", "Oscillator 3", "OSC3 pulse / S&H",
    "Noise", "Input 1", "Env. Follower", "Input 2", "Filter", "Trapezoid", "Env. signal", "Ring mod", "Effects",
    "Joystick Y", "Joystick X"];
var MATRIX_DESTS = ["Ch1 Output", "Scope", "Ch2 Output", "Envelope Signal", "Ringmod A", "Effects", "Filter",
    "Oscillator frequency 1", "Oscillator frequency 2", "Oscillator frequency 3", "Oscillator Shape", "Decay",
    "S&H Input", "Filter Frequency", "Output ch. level 1", "Output ch. level 2"];
var MATRIX_GAINS = [1, 0.7, 0.3];           // the left encoder's pin levels

// ------------------------------------------------------------------ preset defaults

function xyEnv(o) { return merge({ on: false, attack: 0, decay: 200, amount: 1, curve: "linear", retrigger: "restart" }, o); }
function xySlew(o) { return merge({ rise: 0, fall: 0, amount: 1 }, o); }
function xyRet(o) { return merge({ mode: "center", base: SYNTRX_CENTER, time: 300 }, o); }

function merge(base, extra) {
    for (var k in extra) if (extra.hasOwnProperty(k)) base[k] = extra[k];
    return base;
}

/** A slot: source -> axis with an upward window from the centre; o overrides fields (env/slew/ret are objects). */
function xySlot(source, axis, o) {
    o = o || {};
    var s = { enabled: !!(source && source !== "off"), source: source || "off", axis: axis || "x",
        min: SYNTRX_CENTER, max: 127, curve: "linear", invert: false, random: 0,
        env: xyEnv(o.env), slew: xySlew(o.slew), ret: xyRet(o.ret) };
    for (var k in o) if (o.hasOwnProperty(k) && k !== "env" && k !== "slew" && k !== "ret") s[k] = o[k];
    return s;
}

/** Quadrant q listens on channel q+1 like the other targets and plays note 60 on the global channel. */
function xyQuadrant(q) {
    return { id: QUADRANTS[q], label: "", channel: q + 1, note: -1, noteOn: true, outNote: 60, outChannel: 0,
        velocityCurve: "linear", pressureCurve: "linear",
        mods: [xySlot("velocity", "x"), xySlot("pressure", "y"), xySlot(), xySlot()] };
}

function xyGlobal() {
    return { outputMode: "direct", channel: 1, ccX: SYNTRX_CC_X, ccY: SYNTRX_CC_Y, center: SYNTRX_CENTER, policyX: "last", policyY: "last",
        smooth: 0, envScale: 1, rateMs: 10, input: defaultInput() };
}

/** A complete SYNTRX preset with the defaults (not a factory preset: those are SYNTRX_FACTORY). */
function defaultSyntrxPreset() {
    var quads = [];
    for (var q = 0; q < 4; q++) quads.push(xyQuadrant(q));
    return { format: PRESET_FORMAT, version: PRESET_VERSION, target: SYNTRX, id: "", name: "SYNTRX Default", selected: 0,
        global: xyGlobal(), quadrants: quads, matrix: [], notes: "" };
}

// ------------------------------------------------------------------ validation

function readObject(raw, key, errors, where) {
    var v = raw[key];
    if (v === undefined) return {};
    if (typeof v !== "object" || v === null) { errors.push(where + key + " is not an object"); return {}; }
    return v;
}

function validateXYSlot(raw, errors, where) {
    var d = xySlot(), s;
    if (typeof raw !== "object" || raw === null) { errors.push(where + "is not an object"); return d; }
    s = { enabled: raw.enabled === undefined ? d.enabled : !!raw.enabled,
        source: readEnum(raw, "source", SOURCES, d.source, errors, where),
        axis: readEnum(raw, "axis", XY_AXES, d.axis, errors, where),
        min: readInt(raw, "min", 0, 127, d.min, errors, where),
        max: readInt(raw, "max", 0, 127, d.max, errors, where),
        curve: readEnum(raw, "curve", CURVES, d.curve, errors, where),
        invert: !!raw.invert,
        random: readNum(raw, "random", 0, 1, d.random, errors, where) };
    var e = readObject(raw, "env", errors, where), w = where + "env.";
    s.env = { on: !!e.on, attack: readInt(e, "attack", 0, XY_TIME_MAX, d.env.attack, errors, w),
        decay: readInt(e, "decay", 0, XY_TIME_MAX, d.env.decay, errors, w),
        amount: readNum(e, "amount", 0, 1, d.env.amount, errors, w),
        curve: readEnum(e, "curve", CURVES, d.env.curve, errors, w),
        retrigger: readEnum(e, "retrigger", XY_RETRIGGERS, d.env.retrigger, errors, w) };
    var sl = readObject(raw, "slew", errors, where);
    w = where + "slew.";
    s.slew = { rise: readInt(sl, "rise", 0, XY_TIME_MAX, d.slew.rise, errors, w),
        fall: readInt(sl, "fall", 0, XY_TIME_MAX, d.slew.fall, errors, w),
        amount: readNum(sl, "amount", 0, 1, d.slew.amount, errors, w) };
    var r = readObject(raw, "ret", errors, where);
    w = where + "ret.";
    s.ret = { mode: readEnum(r, "mode", XY_RETURNS, d.ret.mode, errors, w),
        base: readInt(r, "base", 0, 127, d.ret.base, errors, w),
        time: readInt(r, "time", 0, XY_TIME_MAX, d.ret.time, errors, w) };
    if (s.source === "off") s.enabled = false;
    return s;
}

function validateXYQuadrant(raw, q, errors) {
    var d = xyQuadrant(q), where = "quadrants." + QUADRANTS[q] + ".";
    if (typeof raw !== "object" || raw === null) { errors.push(where + "is not an object"); return d; }
    var mods = [];
    for (var s = 0; s < SLOTS; s++) {
        var rs = Array.isArray(raw.mods) ? raw.mods[s] : undefined;
        mods.push(rs === undefined ? d.mods[s] : validateXYSlot(rs, errors, where + "mods." + (s + 1) + "."));
    }
    if (raw.mods !== undefined && !Array.isArray(raw.mods)) errors.push(where + "mods must be a list");
    return { id: QUADRANTS[q], label: typeof raw.label === "string" ? raw.label.substring(0, 24) : "",
        channel: readInt(raw, "channel", 1, 16, d.channel, errors, where),
        note: readInt(raw, "note", -1, 127, d.note, errors, where),
        noteOn: raw.noteOn === undefined ? d.noteOn : !!raw.noteOn,
        outNote: readInt(raw, "outNote", 0, 127, d.outNote, errors, where),
        outChannel: readInt(raw, "outChannel", 0, 16, d.outChannel, errors, where),
        velocityCurve: readEnum(raw, "velocityCurve", CURVES, d.velocityCurve, errors, where),
        pressureCurve: readEnum(raw, "pressureCurve", CURVES, d.pressureCurve, errors, where),
        mods: mods };
}

function validateMatrix(raw, errors) {
    var list = [];
    if (raw === undefined) return list;
    if (!Array.isArray(raw)) { errors.push("matrix must be a list"); return list; }
    for (var i = 0; i < raw.length && i < 16; i++) {
        var pin = raw[i] || {};
        if (MATRIX_SOURCES.indexOf(pin.source) < 0 || MATRIX_DESTS.indexOf(pin.dest) < 0 || MATRIX_GAINS.indexOf(pin.gain) < 0) {
            errors.push("matrix." + (i + 1) + " needs a matrix source, destination and gain 1 / 0.7 / 0.3");
        } else list.push({ source: pin.source, dest: pin.dest, gain: pin.gain });
    }
    return list;
}

/** Checks a SYNTRX preset like validatePreset does for the other targets: defaults fill gaps, bad fields are reported.
 *  @param {object} raw  parsed JSON
 *  @return {{ok: boolean, preset: object, errors: string[]}} */
function validateSyntrxPreset(raw) {
    var errors = [], p = defaultSyntrxPreset();
    if (typeof raw !== "object" || raw === null || raw.format !== PRESET_FORMAT) {
        return { ok: false, preset: p, errors: ["not an AVO BOP preset (format must be '" + PRESET_FORMAT + "')"] };
    }
    if (!isNum(raw.version) || raw.version > PRESET_VERSION) {
        return { ok: false, preset: p, errors: ["preset version " + raw.version + " is newer than this AVO BOP (" + PRESET_VERSION + ")"] };
    }
    if (raw.target !== SYNTRX) return { ok: false, preset: p, errors: ["not a SYNTRX II preset"] };
    if (typeof raw.name === "string" && raw.name.length) p.name = raw.name.substring(0, 32);
    if (typeof raw.id === "string") p.id = raw.id.substring(0, 32);
    if (typeof raw.notes === "string") p.notes = raw.notes.substring(0, 400);
    p.selected = readInt(raw, "selected", 0, 3, 0, errors, "");
    var g = raw.global || {}, pg = p.global, w = "global.";
    pg.outputMode = readEnum(g, "outputMode", ["direct", "split"], pg.outputMode, errors, w);
    pg.channel = readInt(g, "channel", 1, 16, pg.channel, errors, w);
    pg.ccX = readInt(g, "ccX", 0, 119, pg.ccX, errors, w);
    pg.ccY = readInt(g, "ccY", 0, 119, pg.ccY, errors, w);
    if (pg.ccX === pg.ccY) { errors.push("global.ccX and ccY must differ"); pg.ccX = SYNTRX_CC_X; pg.ccY = SYNTRX_CC_Y; }
    pg.center = readInt(g, "center", 0, 127, pg.center, errors, w);
    pg.policyX = readEnum(g, "policyX", XY_POLICIES, pg.policyX, errors, w);
    pg.policyY = readEnum(g, "policyY", XY_POLICIES, pg.policyY, errors, w);
    pg.smooth = readInt(g, "smooth", 0, 2000, pg.smooth, errors, w);
    pg.envScale = readNum(g, "envScale", 0.25, 4, pg.envScale, errors, w);
    pg.rateMs = readInt(g, "rateMs", 2, 100, pg.rateMs, errors, w);
    var gi = g.input || {}, names = ["pressure", "radius", "initialRadius", "relativeRadius"];
    for (var n = 0; n < names.length; n++) pg.input[names[n]] = validateInputSource(gi[names[n]], pg.input[names[n]], errors, "global.input." + names[n] + ".");
    if (gi.acceptChannelPressure !== undefined) pg.input.acceptChannelPressure = !!gi.acceptChannelPressure;
    if (gi.acceptPolyPressure !== undefined) pg.input.acceptPolyPressure = !!gi.acceptPolyPressure;
    if (raw.quadrants !== undefined) {
        if (!Array.isArray(raw.quadrants) || raw.quadrants.length !== 4) errors.push("quadrants must list 4 entries (A-D)");
        else for (var q = 0; q < 4; q++) p.quadrants[q] = validateXYQuadrant(raw.quadrants[q], q, errors);
    }
    p.matrix = validateMatrix(raw.matrix, errors);
    return { ok: true, preset: p, errors: errors };
}

/** Any target: SYNTRX presets here, Rytm / D-Thing presets in core.js. */
function validateAnyPreset(raw) {
    return raw && typeof raw === "object" && raw.target === SYNTRX ? validateSyntrxPreset(raw) : validatePreset(raw);
}

// ------------------------------------------------------------------ factory presets (docs/SYNTRX.md)
// Written as overrides of the defaults and validated on use, so they can never drift from the schema.

function fx(source, axis, o) { return xySlot(source, axis, o); }
function off() { return xySlot(); }
function pin(source, dest, gain) { return { source: source, dest: dest, gain: gain }; }

function factoryQuad(q, o, mods) {
    var quad = merge(xyQuadrant(q), o);
    while (mods.length < SLOTS) mods.push(off());
    quad.mods = mods;
    return quad;
}

function factoryPreset(id, name, notes, global, quads, matrix) {
    var p = defaultSyntrxPreset();
    p.id = id; p.name = name; p.notes = notes;
    merge(p.global, global);
    p.quadrants = quads;
    p.matrix = matrix;
    return p;
}

var PERC_ENV = { on: true, attack: 0, decay: 160, amount: 1, curve: "exp" };
var PERC_SLEW = { rise: 0, fall: 40, amount: 1 };   // no rise: the hit lands before its note
var PERC_RET = { mode: "center" };

function factoryPercussive() {
    function env(o) { return merge({ env: PERC_ENV, slew: PERC_SLEW, ret: PERC_RET }, o || {}); }
    function cont(o) { return merge({ slew: PERC_SLEW, ret: PERC_RET }, o || {}); }
    return factoryPreset("sx1", "01 PERCUSSIVE XY",
        "Rhythmic filter / amplitude hits: fast response, short envelopes, back to centre on release.",
        { policyX: "max", policyY: "max" },
        [factoryQuad(0, { outNote: 36, pressureCurve: "exp" }, [fx("velocity", "x", env()), fx("pressure", "y", cont())]),
            factoryQuad(1, { outNote: 43 }, [fx("velocity", "y", env()), fx("radius", "x", cont())]),
            factoryQuad(2, { outNote: 48, pressureCurve: "exp" }, [fx("radius", "x", cont()), fx("pressure", "y", cont())]),
            factoryQuad(3, { outNote: 31 }, [fx("velocity", "x", env()), fx("relativeRadius", "y", cont({ min: 0, max: 127 }))])],
        [pin("Joystick X", "Filter Frequency", 1), pin("Joystick Y", "Output ch. level 1", 1)]);
}

function factoryAcid() {
    var slew = { rise: 40, fall: 160, amount: 1 }, glide = { mode: "timed", time: 450 };
    function pr(o) { return merge({ slew: slew, ret: glide }, o || {}); }
    return factoryPreset("sx2", "02 ACID PRESSURE",
        "Pressure holds the sweep, medium slew, timed glide-back (RETURN TIME). Pad D holds its last value.",
        { policyX: "sum", policyY: "max" },
        [factoryQuad(0, { outNote: 33, pressureCurve: "log" }, [fx("pressure", "x", pr()), fx("radius", "y", pr())]),
            factoryQuad(1, { outNote: 36, velocityCurve: "exp", pressureCurve: "log" },
                [fx("velocity", "x", pr({ env: { on: true, attack: 0, decay: 350, amount: 1, curve: "exp" } })), fx("pressure", "y", pr())]),
            factoryQuad(2, { outNote: 40, pressureCurve: "log" }, [fx("initialRadius", "x", pr()), fx("pressure", "y", pr())]),
            factoryQuad(3, { outNote: 45, pressureCurve: "log" },
                [fx("relativeRadius", "x", pr({ min: 0, ret: { mode: "hold" } })), fx("pressure", "y", pr({ ret: { mode: "hold" } }))])],
        [pin("Joystick X", "Filter Frequency", 1), pin("Joystick Y", "Oscillator Shape", 0.7)]);
}

function factoryDrone() {
    var slew = { rise: 900, fall: 2500, amount: 1 }, hold = { mode: "hold" };
    function sl(o) { return merge({ slew: slew, ret: hold }, o || {}); }
    return factoryPreset("sx3", "03 DRONE MORPH",
        "No notes: patch a drone on the synth. Slow slews, every pad holds its last value; depth differs per pad.",
        { policyX: "average", policyY: "average", smooth: 120 },
        [factoryQuad(0, { noteOn: false }, [fx("pressure", "x", sl({ max: 100 })), fx("radius", "y", sl())]),
            factoryQuad(1, { noteOn: false }, [fx("pressure", "y", sl({ max: 110 })), fx("radius", "x", sl({ max: 90 }))]),
            factoryQuad(2, { noteOn: false }, [fx("relativeRadius", "x", sl({ min: 40, max: 88 })), fx("pressure", "y", sl({ max: 96 }))]),
            factoryQuad(3, { noteOn: false }, [fx("initialRadius", "y", sl({ min: 20, max: 127 })), fx("pressure", "x", sl({ max: 80 }))])],
        [pin("Joystick X", "Oscillator frequency 1", 0.3), pin("Joystick Y", "Filter Frequency", 1)]);
}

function factoryChaos() {
    var env = { on: true, attack: 0, decay: 90, amount: 1, curve: "exp" }, fast = { rise: 0, fall: 15, amount: 1 };
    function hit(o) { return merge({ env: env, slew: fast, random: 0.35, ret: { mode: "center" } }, o || {}); }
    function cont(o) { return merge({ slew: fast, ret: { mode: "center" } }, o || {}); }
    return factoryPreset("sx4", "04 RHYTHMIC CHAOS",
        "Fast envelopes with RANDOM per hit, fast return, X up / Y down polarity per slot.",
        { policyX: "sum", policyY: "last" },
        [factoryQuad(0, { outNote: 36 }, [fx("velocity", "x", hit()), fx("velocity", "y", hit({ max: 0 }))]),
            factoryQuad(1, { outNote: 37 }, [fx("velocity", "x", hit({ invert: true })), fx("pressure", "y", cont({ max: 0 }))]),
            factoryQuad(2, { outNote: 42 }, [fx("radius", "x", cont()), fx("velocity", "y", hit({ invert: true, max: 0 }))]),
            factoryQuad(3, { outNote: 30 }, [fx("pressure", "x", cont({ invert: true, max: 0 })), fx("relativeRadius", "y", cont({ min: 0 }))])],
        [pin("Joystick X", "Oscillator frequency 2", 0.7), pin("Joystick Y", "Filter Frequency", 1)]);
}

function factoryDrums() {
    function env(decay, curve) { return { on: true, attack: 0, decay: decay, amount: 1, curve: curve }; }
    var slew = { rise: 5, fall: 60, amount: 1 };
    return factoryPreset("sx5", "05 XY DRUM MACHINE",
        "Four drum zones: own note, response curve, decay and release per pad.",
        { policyX: "last", policyY: "last" },
        [factoryQuad(0, { outNote: 36 }, [fx("velocity", "x", { env: env(120, "exp"), ret: { mode: "center" } }),
            fx("pressure", "y", { slew: slew, ret: { mode: "center" } })]),
            factoryQuad(1, { outNote: 50, velocityCurve: "exp" }, [fx("velocity", "y", { curve: "exp", env: env(250, "linear"), ret: { mode: "timed", time: 200 } }),
                fx("initialRadius", "x", { ret: { mode: "timed", time: 200 } })]),
            factoryQuad(2, { outNote: 62, velocityCurve: "log", pressureCurve: "log" }, [fx("pressure", "x", { curve: "log", slew: slew, ret: { mode: "base", base: 40 } }),
                fx("relativeRadius", "y", { min: 0, env: env(60, "exp"), ret: { mode: "base", base: 40 } })]),
            factoryQuad(3, { outNote: 74, velocityCurve: "scurve" }, [fx("velocity", "xy", { curve: "scurve", env: env(500, "scurve"), ret: { mode: "timed", time: 600 } }),
                fx("pressure", "y", { slew: slew, ret: { mode: "timed", time: 600 } })])],
        [pin("Joystick X", "Filter Frequency", 1), pin("Joystick Y", "Output ch. level 1", 1)]);
}

var SYNTRX_FACTORY = [factoryPercussive, factoryAcid, factoryDrone, factoryChaos, factoryDrums];
var SYNTRX_FACTORY_NAMES = ["01 PERCUSSIVE XY", "02 ACID PRESSURE", "03 DRONE MORPH", "04 RHYTHMIC CHAOS", "05 XY DRUM MACHINE"];

/** Factory preset i (0-4), validated like a file (the JSON round trip makes it plain data). */
function syntrxFactory(i) { return validateSyntrxPreset(clone(SYNTRX_FACTORY[clamp(i, 0, SYNTRX_FACTORY.length - 1)]())).preset; }

// ------------------------------------------------------------------ runtime state

function xyAxis(center) { return { y: center, target: center, sent: null, sentAt: -1e9, engaged: false, pending: false }; }

function xySources() {
    return { velocity: 0, pressure: 0, radius: 0, initialRadius: 0, relativeRadius: 0.5,
        haveInitialRadius: false, haveRelativeRadius: false };
}

/** Runtime state for a SYNTRX preset. macros are the panel's Mod 1-4 macros (shared with the other targets);
 *  rand is injectable for tests. Times are absolute milliseconds passed in by the caller.
 *  @return {object} state */
function createXYState(preset, macros, rand) {
    if (!macros) { macros = []; for (var m = 0; m < SLOTS; m++) macros.push(defaultMacro()); }
    var c = preset.global.center;
    return { preset: preset, macros: macros, rand: rand || Math.random, now: null, seq: 0,
        sources: [xySources(), xySources(), xySources(), xySources()], held: [0, 0, 0, 0],
        seenNote: [false, false, false, false], active: {}, outRefs: {}, slots: {},
        axes: { x: xyAxis(c), y: xyAxis(c) }, busy: false };
}

function rtFor(state, q, s) {
    var key = q + ":" + s, rt = state.slots[key];
    if (!rt) {
        rt = state.slots[key] = { q: q, s: s, active: false, frozen: false, x: 0, rnd: 0, seq: 0, released: false,
            env: { stage: "idle", t: 0, level: 0 }, slewed: state.preset.global.center, out: state.preset.global.center,
            want: state.preset.global.center, ret: null };
    }
    return rt;
}

function outChannel(preset, quad) { return quad.outChannel > 0 ? quad.outChannel : preset.global.channel; }

// ------------------------------------------------------------------ the three processors

/** Envelope generator: attack 0->1, then decay 1->0 shaped by the curve. Times scale with global.envScale. */
function envAdvance(env, spec, scale, dt) {
    if (env.stage === "idle") return;
    env.t += dt;
    if (env.stage === "attack") {
        var a = spec.attack * scale;
        if (a > 0 && env.t < a) { env.level = env.t / a; return; }
        env.stage = "decay";      // the time past the peak carries into the decay
        env.t = a > 0 ? env.t - a : env.t;
    }
    if (env.stage === "decay") {
        var d = spec.decay * scale;
        if (d <= 0 || env.t >= d) { env.stage = "idle"; env.level = 0; return; }
        env.level = applyCurve(1 - env.t / d, spec.curve);
    }
}

function envStart(env, spec, scale) {
    var from = spec.retrigger === "legato" && env.stage !== "idle" ? env.level : 0, a = spec.attack * scale;
    env.stage = "attack";
    env.t = a > 0 ? from * a : 0;
    env.level = from;
    envAdvance(env, spec, scale, 0);   // a zero attack goes straight to the peak
}

/** Slew limiter: moves y towards target, rise / fall = ms for a full 0-127 sweep (0 = instant). */
function slewTowards(y, target, spec, dt) {
    var time = target > y ? spec.rise : spec.fall;
    if (time <= 0) return target;
    var step = 127 * dt / time;
    if (Math.abs(target - y) <= step) return target;
    return y + (target > y ? step : -step);
}

/** The slot's value before slew: envelope, random offset, invert, curve, macro, min..max. */
function slotWant(state, slot, rt) {
    var src = state.sources[rt.q], macro = state.macros[rt.s];
    var x = rt.frozen ? rt.x : src[slot.source];
    if (slot.env.on) x = x * (1 - slot.env.amount + slot.env.amount * rt.env.level);
    x = clamp(x + rt.rnd, 0, 1);
    if (slot.invert) x = 1 - x;
    x = applyCurve(x, slot.curve) * macro.depth;
    x = macro.lo + x * (macro.hi - macro.lo);
    return slot.min + x * (slot.max - slot.min);
}

/** Return / hold: where a released slot goes. Returns the value to head for, or null to keep following the source. */
function returnTarget(state, slot, rt, dt) {
    var r = rt.ret;
    if (!r) return null;
    if (r.mode === "timed") {
        r.t += dt;
        return r.time <= 0 || r.t >= r.time ? r.to : r.from + (r.to - r.from) * (r.t / r.time);
    }
    return r.to;
}

// ------------------------------------------------------------------ slots and axes

/** seq = the touch this activation belongs to (one hit = one touch for all of a quadrant's slots). */
function slotActivate(state, slot, rt, hit, seq) {
    if (!rt.active) { rt.slewed = rt.out = state.preset.global.center; }
    rt.active = true; rt.frozen = false; rt.released = false; rt.ret = null;
    rt.seq = seq;
    if (hit) {
        rt.rnd = slot.random > 0 ? (state.rand() * 2 - 1) * slot.random * 0.5 : 0;
        if (slot.env.on) envStart(rt.env, slot.env, state.preset.global.envScale);
    }
}

function quadHit(state, q) {
    var mods = state.preset.quadrants[q].mods, seq = ++state.seq;
    for (var s = 0; s < SLOTS; s++) if (mods[s].enabled) slotActivate(state, mods[s], rtFor(state, q, s), true, seq);
}

function quadRelease(state, q) {
    var mods = state.preset.quadrants[q].mods, c = state.preset.global.center;
    for (var s = 0; s < SLOTS; s++) {
        var rt = state.slots[q + ":" + s], slot = mods[s];
        if (!rt || !rt.active) continue;
        rt.released = true;
        if (slot.ret.mode === "hold") { rt.frozen = true; rt.x = state.sources[q][slot.source]; continue; }
        var to = slot.ret.mode === "center" ? c : slot.ret.base;
        rt.ret = { mode: slot.ret.mode, to: to, from: rt.out, t: 0, time: slot.ret.time };
    }
}

/** Moves every active slot forward by dt and reports whether anything is still in motion. */
function advanceSlots(state, dt) {
    var moving = false, quads = state.preset.quadrants;
    for (var key in state.slots) {
        if (!state.slots.hasOwnProperty(key)) continue;
        var rt = state.slots[key], slot = quads[rt.q].mods[rt.s];
        if (!rt.active) continue;
        if (!slot.enabled || !state.macros[rt.s].on) { rt.active = false; continue; }
        if (slot.env.on) envAdvance(rt.env, slot.env, state.preset.global.envScale, dt);
        var back = returnTarget(state, slot, rt, dt);
        rt.want = back === null ? slotWant(state, slot, rt) : back;
        rt.slewed = slewTowards(rt.slewed, rt.want, slot.slew, dt);
        rt.out = rt.want + (rt.slewed - rt.want) * slot.slew.amount;
        var settled = Math.abs(rt.slewed - rt.want) < XY_SNAP, arrived = rt.ret && settled &&
            (rt.ret.mode !== "timed" || rt.ret.t >= rt.ret.time);
        // back at the centre the slot ends (the axis is free); a custom base is a resting place, held like HOLD
        if (arrived && rt.ret.to === state.preset.global.center) { rt.active = false; continue; }
        if (!settled || (rt.ret && !arrived) || (slot.env.on && rt.env.stage !== "idle")) moving = true;
    }
    return moving;
}

function onAxis(slot, axis) { return slot.axis === axis || slot.axis === "xy"; }

/** Combines the active slots on one axis. LAST = the latest touch (slots of one touch: the larger deflection);
 *  MAX = the larger deflection from the centre (equal: the latest touch).
 *  @return {number|null} value 0-127 (unrounded), null = no slot is active on the axis */
function combineAxis(state, axis) {
    var policy = axis === "x" ? state.preset.global.policyX : state.preset.global.policyY, c = state.preset.global.center;
    var n = 0, sum = 0, best = null, bestSeq = -1, bestDev = -1;
    for (var key in state.slots) {
        if (!state.slots.hasOwnProperty(key)) continue;
        var rt = state.slots[key];
        if (!rt.active || !onAxis(state.preset.quadrants[rt.q].mods[rt.s], axis)) continue;
        n++;
        sum += policy === "sum" ? rt.out - c : rt.out;
        var dev = Math.abs(rt.out - c);
        if ((policy === "last" && (rt.seq > bestSeq || (rt.seq === bestSeq && dev > bestDev))) ||
            (policy === "max" && (dev > bestDev || (dev === bestDev && rt.seq > bestSeq)))) {
            best = rt.out; bestSeq = rt.seq; bestDev = dev;
        }
    }
    if (!n) return null;
    if (policy === "sum") return clamp(c + sum, 0, 127);
    if (policy === "average") return sum / n;
    return best;
}

/** One CC per axis at most: only a changed integer, and not sooner than rateMs after the last (force: a hit). */
function flushAxis(state, out, name, now, force) {
    var a = state.axes[name], g = state.preset.global, v = clamp(Math.round(a.y), 0, 127);
    a.pending = false;
    if (!a.engaged && a.sent === null) return;
    if (v === a.sent) return;
    if (!force && now - a.sentAt < g.rateMs) { a.pending = true; return; }
    a.sent = v;
    a.sentAt = now;
    var cc = name === "x" ? g.ccX : g.ccY;
    out.push({ ch: g.channel, bytes: [0xB0 + g.channel - 1, cc, v], axis: name, value: v });
}

/** Advances processors to `now`, recombines both axes (with output smoothing) and sends what changed.
 *  @return {object[]} outgoing messages */
function xyStep(state, now, force) {
    var out = [], dt = state.now === null ? 0 : clamp(now - state.now, 0, XY_MAX_DT), g = state.preset.global;
    state.now = now;
    var moving = advanceSlots(state, dt), axes = ["x", "y"];
    for (var i = 0; i < 2; i++) {
        var a = state.axes[axes[i]], v = combineAxis(state, axes[i]);
        if (v !== null) a.engaged = true;
        a.target = v === null ? g.center : v;
        if (g.smooth > 0) a.y += (a.target - a.y) * (1 - Math.exp(-dt / g.smooth));
        else a.y = a.target;
        if (Math.abs(a.target - a.y) < XY_SNAP) a.y = a.target;
        else moving = true;
        flushAxis(state, out, axes[i], now, force);
        if (a.pending) moving = true;
        if (v === null && a.y === a.target && a.sent === Math.round(g.center)) a.engaged = false;   // back at rest
    }
    state.busy = moving;
    return out;
}

// ------------------------------------------------------------------ input

function xyNoteOn(state, out, q, ch, note, vel, now) {
    var key = ch + ":" + note;
    if (state.active[key]) xyNoteOff(state, out, ch, note, now);   // a re-strike before the release
    var quad = state.preset.quadrants[q], srcs = state.sources[q];
    srcs.velocity = applyCurve(vel / 127, quad.velocityCurve);
    if (!srcs.haveInitialRadius) srcs.initialRadius = srcs.radius;
    state.held[q]++;
    state.seenNote[q] = true;
    quadHit(state, q);
    var mods = xyStep(state, now, true);   // the joystick moves before the note, so the hit already carries it
    for (var i = 0; i < mods.length; i++) out.push(mods[i]);
    var ch2 = outChannel(state.preset, quad);
    state.active[key] = { quad: q, ch: quad.noteOn ? ch2 : 0, note: quad.outNote };
    if (!quad.noteOn) return;
    var outKey = ch2 + ":" + quad.outNote, v = Math.max(1, Math.round(127 * srcs.velocity));
    state.outRefs[outKey] = (state.outRefs[outKey] || 0) + 1;
    out.push({ ch: ch2, bytes: [0x90 + ch2 - 1, quad.outNote, v], note: quad.outNote, quad: q });
}

function xyNoteOff(state, out, ch, note, now) {
    var key = ch + ":" + note, held = state.active[key];
    if (!held) return;
    delete state.active[key];
    if (held.ch >= 1) {
        var outKey = held.ch + ":" + held.note;
        state.outRefs[outKey]--;
        if (state.outRefs[outKey] <= 0) {
            delete state.outRefs[outKey];
            out.push({ ch: held.ch, bytes: [0x80 + held.ch - 1, held.note, 0], note: held.note, quad: held.quad });
        }
    }
    state.held[held.quad]--;
    if (state.held[held.quad] <= 0) {
        state.held[held.quad] = 0;
        state.sources[held.quad].haveInitialRadius = false;
        state.sources[held.quad].haveRelativeRadius = false;
        quadRelease(state, held.quad);
    }
}

/** Expression moves a quadrant's slots while it is held — or always, when it has never sent a note (a BopPad preset
 *  without notes). Trailing messages after a release are ignored, so they cannot pull a returned slot back. */
function xyExpression(state, q, found) {
    var quad = state.preset.quadrants[q], srcs = state.sources[q], which = {};
    for (var i = 0; i < found.length; i++) {
        var f = found[i];
        srcs[f.source] = f.source === "pressure" ? applyCurve(f.value, quad.pressureCurve) : f.value;
        which[f.source] = true;
        if (f.source === "initialRadius") srcs.haveInitialRadius = true;
        if (f.source === "relativeRadius") srcs.haveRelativeRadius = true;
    }
    if (which.radius && !srcs.haveRelativeRadius) {
        srcs.relativeRadius = clamp(0.5 + (srcs.radius - srcs.initialRadius) / 2, 0, 1);
        which.relativeRadius = true;
    }
    var live = state.held[q] > 0, gateless = !state.seenNote[q], seq = ++state.seq;
    if (!live && !gateless) return;
    for (var s = 0; s < SLOTS; s++) {
        var slot = quad.mods[s];
        if (!slot.enabled || !which[slot.source]) continue;
        var rt = rtFor(state, q, s);
        if (rt.active && !rt.released) rt.seq = seq;   // last touch follows the hand
        else if (gateless) slotActivate(state, slot, rt, false, seq);
    }
}

/** Translates one incoming MIDI message for the SYNTRX (same claiming rules as core.routeInput).
 *  @param {number[]} bytes  a complete channel message
 *  @param {number} now      ms
 *  @return {{quad: number, out: object[]}} */
function xyInput(state, bytes, now) {
    if (!bytes || bytes.length < 2) return { quad: -1, out: [] };
    var status = bytes[0], kind = status & 0xF0, ch = (status & 0x0F) + 1, q = -1;
    if (kind < 0x80 || kind === 0xF0 || kind === 0xC0) return { quad: -1, out: [] };
    var d1 = bytes[1], d2 = bytes.length > 2 ? bytes[2] : 0;
    var out = xyStep(state, now, false);   // processors catch up to now, so the message acts at its own time
    if (kind === 0x90 && d2 > 0) {
        q = quadrantForNote(state.preset, ch, d1);
        if (q >= 0) xyNoteOn(state, out, q, ch, d1, d2, now);
        return { quad: q, out: out };
    }
    if (kind === 0x80 || kind === 0x90) {
        q = state.active[ch + ":" + d1] ? state.active[ch + ":" + d1].quad : quadrantForNote(state.preset, ch, d1);
        xyNoteOff(state, out, ch, d1, now);
    } else {
        q = quadrantForChannel(state.preset, ch);
        if (q >= 0) xyExpression(state, q, classifyExpression(state.preset.global.input, status, d1, d2));
    }
    var more = xyStep(state, now, false);
    for (var i = 0; i < more.length; i++) out.push(more[i]);
    return { quad: q, out: out };
}

/** Scheduler tick: processors, smoothing and rate-limited CCs. Call while state.busy. */
function xyTick(state, now) { return xyStep(state, now, false); }

/** Every slot ends and both axes go back to the centre at once (RESET, a CC/channel change). With notes, sounding
 *  notes end too (device off, preset load, device switch).
 *  @return {object[]} outgoing messages */
function xyRecenter(state, notes) {
    var out = [], g = state.preset.global, axes = ["x", "y"];
    if (notes) {
        for (var key in state.outRefs) {
            if (!state.outRefs.hasOwnProperty(key)) continue;
            var parts = key.split(":"), ch = +parts[0], note = +parts[1];
            out.push({ ch: ch, bytes: [0x80 + ch - 1, note, 0], note: note });
        }
        state.active = {}; state.outRefs = {}; state.held = [0, 0, 0, 0];
    }
    state.slots = {};
    for (var i = 0; i < 2; i++) {
        var a = state.axes[axes[i]];
        if (a.sent !== null && a.sent !== g.center) {
            out.push({ ch: g.channel, bytes: [0xB0 + g.channel - 1, axes[i] === "x" ? g.ccX : g.ccY, g.center], axis: axes[i], value: g.center });
        }
        state.axes[axes[i]] = xyAxis(g.center);
        if (a.sent !== null) state.axes[axes[i]].sent = g.center;
    }
    state.busy = false;
    return out;
}

/** Replaces the preset: notes end and the joystick is re-centred on the OLD CCs / channel first.
 *  @return {object[]} outgoing messages */
function xyLoadPreset(state, preset) {
    var out = xyRecenter(state, true);
    state.preset = preset;
    state.seenNote = [false, false, false, false];
    state.sources = [xySources(), xySources(), xySources(), xySources()];
    state.axes = { x: xyAxis(preset.global.center), y: xyAxis(preset.global.center) };
    return out;
}

/** True when an edit changes where or how the joystick is sent, so it must be re-centred first. */
function xyOutputChanged(before, after) {
    var a = before.global, b = after.global;
    return a.channel !== b.channel || a.ccX !== b.ccX || a.ccY !== b.ccY || a.center !== b.center;
}

/** Per-quadrant activity for the UI: true while any of its slots contributes. */
function xyQuadActivity(state) {
    var act = [false, false, false, false];
    for (var key in state.slots) if (state.slots.hasOwnProperty(key) && state.slots[key].active) act[state.slots[key].q] = true;
    return act;
}

/** A slot's current contribution as a 0-1 deflection from the centre (meters). */
function xySlotLevel(state, q, s) {
    var rt = state.slots[q + ":" + s];
    if (!rt || !rt.active) return 0;
    return clamp(Math.abs(rt.out - state.preset.global.center) / 64, 0, 1);
}

// ------------------------------------------------------------------ labels for the UIs

/** "Velocity › X · ENV · SLEW" */
function xySlotSummary(preset, q, s) {
    var slot = preset.quadrants[q].mods[s];
    if (slot.source === "off") return "Off";
    var t = (slot.invert ? "−" : "") + SOURCE_LABELS[slot.source] + " › " + XY_AXIS_LABELS[slot.axis];
    if (slot.env.on) t += " · ENV " + slot.env.decay;
    if (slot.slew.rise || slot.slew.fall) t += " · SLEW";
    if (slot.random > 0) t += " · RND";
    return t + " · " + XY_RETURN_TAGS[slot.ret.mode];
}

/** What a quadrant plays, for pad labels: Rytm instrument, D-Thing step, SYNTRX note (or MOD when notes are off). */
function quadName(preset, q) {
    var quad = preset.quadrants[q];
    if (preset.target === SYNTRX) return quad.noteOn ? noteName(quad.outNote) : "MOD";
    if (preset.target === "dthing") return "ST " + (quad.instrument + 1);
    return INSTRUMENTS[quad.instrument];
}

function deviceLabel(preset) { return DEVICE_LABELS[preset.target] || DEVICE_LABELS.rytm; }

if (typeof module !== "undefined") {
    module.exports = { SYNTRX: SYNTRX, SYNTRX_CC_X: SYNTRX_CC_X, SYNTRX_CC_Y: SYNTRX_CC_Y, SYNTRX_CENTER: SYNTRX_CENTER,
        DEVICES: DEVICES, DEVICE_LABELS: DEVICE_LABELS, XY_AXES: XY_AXES, XY_POLICIES: XY_POLICIES,
        XY_RETURNS: XY_RETURNS, XY_RETRIGGERS: XY_RETRIGGERS, MATRIX_SOURCES: MATRIX_SOURCES,
        MATRIX_DESTS: MATRIX_DESTS, SYNTRX_FACTORY_NAMES: SYNTRX_FACTORY_NAMES, defaultSyntrxPreset: defaultSyntrxPreset,
        validateSyntrxPreset: validateSyntrxPreset, validateAnyPreset: validateAnyPreset, syntrxFactory: syntrxFactory,
        createXYState: createXYState, xyInput: xyInput, xyTick: xyTick, xyRecenter: xyRecenter,
        xyLoadPreset: xyLoadPreset, xyOutputChanged: xyOutputChanged, xyQuadActivity: xyQuadActivity,
        xySlotLevel: xySlotLevel, xySlotSummary: xySlotSummary, quadName: quadName, deviceLabel: deviceLabel,
        combineAxis: combineAxis, slewTowards: slewTowards };
}
