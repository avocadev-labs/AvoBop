// Unit checks of m4l/js/syntrx.js: SYNTRX presets, the envelope / slew / return processors, axis policies, CC traffic
// and re-centring. Prints failures and one summary line.
var core = require("../m4l/js/core.js");
var sx = require("../m4l/js/syntrx.js");
var check = require("./check.js");

/** A SYNTRX preset with every slot off, then `edit(p)` applied, validated. */
function presetWith(edit) {
    var p = sx.defaultSyntrxPreset();
    p.quadrants.forEach(function (q) { q.mods.forEach(function (m) { m.source = "off"; m.enabled = false; }); });
    if (edit) edit(p);
    var res = sx.validateSyntrxPreset(JSON.parse(JSON.stringify(p)));
    check.eq(res.errors, [], "test preset is valid");
    return res.preset;
}

function slot(p, q, s, fields) {
    var m = p.quadrants[q].mods[s];
    for (var k in fields) if (fields.hasOwnProperty(k)) m[k] = fields[k];
    m.enabled = m.source !== "off";
}

function bytes(out) { return out.map(function (m) { return m.bytes; }); }
function ccs(out) { return out.filter(function (m) { return m.axis; }).map(function (m) { return m.axis + m.value; }); }

// ---------------------------------------------------------------- presets
(function () {
    var d = sx.validateSyntrxPreset(JSON.parse(JSON.stringify(sx.defaultSyntrxPreset())));
    check.eq([d.ok, d.errors], [true, []], "the default SYNTRX preset validates");
    check.eq([d.preset.global.ccX, d.preset.global.ccY, d.preset.global.center], [70, 71, 64], "joystick defaults CC 70 / 71, centre 64");
    check.eq(sx.SYNTRX_FACTORY_NAMES.length, 5, "five factory presets");
    for (var i = 0; i < 5; i++) {
        var f = sx.syntrxFactory(i), res = sx.validateSyntrxPreset(JSON.parse(JSON.stringify(f)));
        check.eq(res.errors, [], "factory " + (i + 1) + " validates without fixes");
        check.eq(f.name, sx.SYNTRX_FACTORY_NAMES[i], "factory " + (i + 1) + " name");
        check.eq(f.matrix.length >= 2, true, "factory " + (i + 1) + " suggests matrix pins");
    }
    function map(i) {
        return sx.syntrxFactory(i).quadrants.map(function (q) {
            return q.mods.filter(function (m) { return m.enabled; }).map(function (m) {
                return (m.invert ? "-" : "") + m.source + ">" + m.axis;
            }).join(" ");
        });
    }
    check.eq(map(0), ["velocity>x pressure>y", "velocity>y radius>x", "radius>x pressure>y", "velocity>x relativeRadius>y"],
        "01 PERCUSSIVE XY quadrant map");
    check.eq(map(1), ["pressure>x radius>y", "velocity>x pressure>y", "initialRadius>x pressure>y", "relativeRadius>x pressure>y"],
        "02 ACID PRESSURE quadrant map");
    check.eq(map(2), ["pressure>x radius>y", "pressure>y radius>x", "relativeRadius>x pressure>y", "initialRadius>y pressure>x"],
        "03 DRONE MORPH quadrant map");
    check.eq(map(3), ["velocity>x velocity>y", "-velocity>x pressure>y", "radius>x -velocity>y", "-pressure>x relativeRadius>y"],
        "04 RHYTHMIC CHAOS quadrant map");
    check.eq(map(4), ["velocity>x pressure>y", "velocity>y initialRadius>x", "pressure>x relativeRadius>y", "velocity>xy pressure>y"],
        "05 XY DRUM MACHINE quadrant map");
    check.eq(sx.syntrxFactory(2).quadrants.map(function (q) { return q.noteOn; }), [false, false, false, false], "DRONE: notes off");
    check.eq(sx.syntrxFactory(2).quadrants[0].mods[0].ret.mode, "hold", "DRONE: holds the last value");
    check.eq(sx.syntrxFactory(4).quadrants.map(function (q) { return q.outNote; }), [36, 50, 62, 74], "DRUMS: a note per pad");

    var bad = sx.defaultSyntrxPreset();
    bad.global.ccY = 70;
    bad.quadrants[0].mods[0].axis = "z";
    bad.matrix = [{ source: "Joystick X", dest: "Nowhere", gain: 1 }];
    var r = sx.validateSyntrxPreset(bad);
    check.eq([r.ok, r.errors.length, r.preset.global.ccX, r.preset.global.ccY, r.preset.quadrants[0].mods[0].axis, r.preset.matrix],
        [true, 3, 70, 71, "x", []], "bad CC pair, axis and matrix pin are reported and defaulted");
    check.eq(sx.validateAnyPreset(core.defaultPreset("rytm")).preset.target, "rytm", "validateAnyPreset hands Rytm presets to core");
    var edited = core.applyEdit(d.preset, "global.ccX", 74, sx.validateSyntrxPreset);
    check.eq([edited.ok, edited.preset.global.ccX], [true, 74], "applyEdit with the SYNTRX validator");
    check.eq(core.applyEdit(d.preset, "global.ccX", 71, sx.validateSyntrxPreset).ok, false, "an edit making CC X = CC Y is refused");
})();

// ---------------------------------------------------------------- hit, note and envelope
(function () {
    var p = presetWith(function (p) {
        slot(p, 0, 0, { source: "velocity", axis: "x", env: { on: true, attack: 0, decay: 100, amount: 1, curve: "linear" } });
        p.quadrants[0].outNote = 48;
        p.quadrants[1].noteOn = false;
        p.quadrants[2].outChannel = 5;
    });
    var st = sx.createXYState(p);
    var r = sx.xyInput(st, [0x90, 60, 127], 0);
    check.eq([r.quad, bytes(r.out)], [0, [[0xB0, 70, 127], [0x90, 48, 127]]], "A hit: joystick X first, then the note on ch 1");
    check.eq(st.busy, true, "an envelope keeps the scheduler running");
    check.eq(ccs(sx.xyTick(st, 50)), ["x96"], "decay halfway: X halfway back to the centre");
    check.eq(ccs(sx.xyTick(st, 100)), ["x64"], "decay done: X at the centre");
    sx.xyTick(st, 110);
    check.eq(st.busy, false, "settled: no more ticks needed");
    check.eq(bytes(sx.xyInput(st, [0x80, 60, 0], 200).out), [[0x80, 48, 0]], "release: note-off, nothing else to send");
    check.eq(bytes(sx.xyInput(st, [0x91, 60, 90], 300).out), [], "B with notes off sends no note");
    check.eq(bytes(sx.xyInput(st, [0x92, 60, 90], 310).out), [[0x94, 60, 90]], "C plays on its own out channel 5");
})();

(function () {
    var p = presetWith(function (p) {
        slot(p, 0, 0, { source: "velocity", axis: "y", env: { on: true, attack: 100, decay: 100, amount: 1, curve: "linear", retrigger: "legato" }, ret: { mode: "hold" } });
        p.quadrants[0].velocityCurve = "exp";
    });
    var st = sx.createXYState(p);
    check.eq(bytes(sx.xyInput(st, [0x90, 60, 127], 0).out), [[0xB0, 71, 64], [0x90, 60, 127]], "attack starts at 0: Y engages at the centre, then the note");
    check.eq(ccs(sx.xyTick(st, 50)), ["y96"], "attack halfway");
    check.eq(ccs(sx.xyTick(st, 100)), ["y127"], "attack peak");
    sx.xyInput(st, [0x80, 60, 0], 120);
    var out = sx.xyInput(st, [0x90, 60, 127], 150).out;
    check.eq(ccs(out).length === 0 || ccs(out)[0] !== "y64", true, "legato: a re-hit continues from the current level, not from 0");
    var st2 = sx.createXYState(p);
    check.eq(bytes(sx.xyInput(st2, [0x90, 60, 64], 0).out).pop(), [0x90, 60, 32], "velocity response exp: note velocity 64 -> 32");
})();

// ---------------------------------------------------------------- slew and return modes
(function () {
    var p = presetWith(function (p) {
        slot(p, 0, 0, { source: "pressure", axis: "x", slew: { rise: 127, fall: 0, amount: 1 }, ret: { mode: "center" } });
        slot(p, 1, 0, { source: "pressure", axis: "y", ret: { mode: "base", base: 20 } });
        slot(p, 2, 0, { source: "pressure", axis: "y", ret: { mode: "timed", base: 64, time: 100 } });
        slot(p, 3, 0, { source: "pressure", axis: "x", ret: { mode: "hold" } });
    });
    var st = sx.createXYState(p);
    sx.xyInput(st, [0x90, 60, 100], 0);
    check.eq(ccs(sx.xyInput(st, [0xB0, 20, 127], 0).out), [], "rise 127 ms: no jump at once (the hit already sent the centre)");
    check.eq(ccs(sx.xyTick(st, 32)), ["x96"], "rise: 32 CC steps in 32 ms");
    check.eq(ccs(sx.xyTick(st, 63)), ["x127"], "rise: at the target");
    check.eq(ccs(sx.xyInput(st, [0x80, 60, 0], 80).out), ["x64"], "fall 0 + CENTER: straight back on release");
    check.eq(st.busy, false, "centre reached: slot ends");

    st = sx.createXYState(p);
    sx.xyInput(st, [0x91, 60, 100], 0);
    check.eq(ccs(sx.xyInput(st, [0xB1, 20, 127], 10).out), ["y127"], "B pressure -> Y");
    check.eq(ccs(sx.xyInput(st, [0x81, 60, 0], 20).out), ["y20"], "BASE: release goes to the custom base 20");
    sx.xyTick(st, 40);
    check.eq([st.busy, st.axes.y.sent], [false, 20], "BASE: the axis rests at the base (only a return to the centre frees it)");

    st = sx.createXYState(p);
    sx.xyInput(st, [0x92, 60, 100], 0);
    sx.xyInput(st, [0xB2, 20, 127], 10);
    sx.xyInput(st, [0x82, 60, 0], 10);
    check.eq(ccs(sx.xyTick(st, 60)), ["y96"], "TIMED: halfway back after half the time (linear)");
    check.eq(ccs(sx.xyTick(st, 110)), ["y64"], "TIMED: at the base when the time is up");

    st = sx.createXYState(p);
    sx.xyInput(st, [0x93, 60, 100], 0);
    sx.xyInput(st, [0xB3, 20, 100], 10);
    check.eq(ccs(sx.xyInput(st, [0x83, 60, 0], 20).out), [], "HOLD: release sends nothing");
    check.eq(ccs(sx.xyInput(st, [0xB3, 20, 0], 40).out), [], "HOLD: trailing pressure after the release is ignored");
    check.eq([st.busy, st.axes.x.sent], [false, 114], "HOLD: X stays at its last value, scheduler idle");
    check.eq(ccs(sx.xyRecenter(st, false)), ["x64"], "RESET recentres a held axis");
})();

// ---------------------------------------------------------------- combination policies
(function () {
    function run(policy) {
        var p = presetWith(function (p) {
            p.global.policyX = policy;
            slot(p, 0, 0, { source: "pressure", axis: "x", ret: { mode: "hold" } });
            slot(p, 1, 0, { source: "pressure", axis: "x", min: 64, max: 0, ret: { mode: "hold" } });
        });
        var st = sx.createXYState(p);
        sx.xyInput(st, [0x90, 60, 100], 0);
        sx.xyInput(st, [0xB0, 20, 127], 10);   // A: 127 (+63)
        sx.xyInput(st, [0x91, 60, 100], 20);
        sx.xyInput(st, [0xB1, 20, 64], 30);    // B: 64 -> 64 + 64/127 * -64 = 31.7 (-32)
        sx.xyTick(st, 50);
        return st.axes.x.sent;
    }
    check.eq(run("last"), 32, "LAST TOUCH: B touched last");
    check.eq(run("max"), 127, "MAXIMUM: the largest deflection from the centre (A +63 beats B -32)");
    check.eq(run("sum"), 95, "SUM: 64 + 63 - 32, clipped to 0-127");
    check.eq(run("average"), 79, "AVERAGE of 127 and 31.7");
    var p = presetWith(function (p) {
        p.global.policyX = "sum";
        slot(p, 0, 0, { source: "pressure", axis: "x", ret: { mode: "hold" } });
        slot(p, 1, 0, { source: "pressure", axis: "x", ret: { mode: "hold" } });
    });
    var st = sx.createXYState(p);
    sx.xyInput(st, [0x90, 60, 100], 0); sx.xyInput(st, [0xB0, 20, 127], 10);
    sx.xyInput(st, [0x91, 60, 100], 20); sx.xyInput(st, [0xB1, 20, 127], 30); sx.xyTick(st, 50);
    check.eq(st.axes.x.sent, 127, "SUM clips at 127");
})();

// ---------------------------------------------------------------- traffic, macros, gateless input, random, panic
(function () {
    var p = presetWith(function (p) { slot(p, 0, 0, { source: "pressure", axis: "x" }); slot(p, 0, 1, { source: "radius", axis: "y" }); });
    var st = sx.createXYState(p);
    sx.xyInput(st, [0x90, 60, 100], 0);
    check.eq(ccs(sx.xyInput(st, [0xB0, 20, 100], 10).out), ["x114"], "first change goes out");
    check.eq(ccs(sx.xyInput(st, [0xB0, 20, 110], 14).out), [], "a second change within rateMs waits");
    check.eq(st.busy, true, "…and keeps the scheduler running");
    check.eq(ccs(sx.xyTick(st, 21)), ["x119"], "the tick sends the latest value only");
    check.eq(ccs(sx.xyInput(st, [0xB0, 20, 110], 30).out), [], "an unchanged value is never resent");
    check.eq(ccs(sx.xyInput(st, [0xB0, 21, 127], 31).out), ["y127"], "each axis has its own rate limit");
    st.macros[0].on = false;
    check.eq(ccs(sx.xyTick(st, 45)), ["x64"], "Mod 1 Off: the slot stops contributing, X recentres");
    var out = sx.xyLoadPreset(st, sx.syntrxFactory(0));
    check.eq(bytes(out), [[0x80, 60, 0], [0xB0, 71, 64]], "preset load: the held note ends, Y recentred on the old CC (X already centred)");
})();

(function () {
    var p = presetWith(function (p) { slot(p, 0, 0, { source: "pressure", axis: "x", ret: { mode: "center" } }); });
    var st = sx.createXYState(p);
    check.eq(ccs(sx.xyInput(st, [0xB0, 20, 127], 0).out), ["x127"], "a quadrant that never sent a note follows its expression");
    var p2 = presetWith(function (p) { slot(p, 0, 0, { source: "velocity", axis: "x", random: 1 }); });
    var st2 = sx.createXYState(p2, null, function () { return 0; });
    check.eq(ccs(sx.xyInput(st2, [0x90, 60, 127], 0).out), ["x96"], "RANDOM 1 with rand 0: offset -0.5 of the window (64 + 0.5 * 63)");
    var st3 = sx.createXYState(p2, null, function () { return 0.5; });
    check.eq(ccs(sx.xyInput(st3, [0x90, 60, 127], 0).out), ["x127"], "RANDOM with rand 0.5: no offset");
    var all = sx.xyRecenter(st3, true);
    check.eq(bytes(all), [[0x80, 60, 0], [0xB0, 70, 64]], "panic: note-off and X back to the centre");
    check.eq(bytes(sx.xyRecenter(st3, true)), [], "a second panic has nothing left to send");
    var a = sx.syntrxFactory(0), b = sx.syntrxFactory(0);
    b.global.ccX = 74;
    check.eq([sx.xyOutputChanged(a, b), sx.xyOutputChanged(a, sx.syntrxFactory(0))], [true, false], "CC changes need a recentre");
})();

(function () {
    var p = sx.syntrxFactory(4), st = sx.createXYState(p);
    var out = sx.xyInput(st, [0x93, 60, 127], 0).out;
    check.eq(ccs(out), ["x127", "y127"], "DRUMS D: one X+Y slot moves both axes on the hit");
    check.eq(sx.xyQuadActivity(st), [false, false, false, true], "quadrant D is active");
    check.eq(sx.xySlotSummary(p, 3, 0), "Velocity › X+Y · ENV 500 · TIMED", "slot summary");
    check.eq([sx.quadName(p, 0), sx.quadName(sx.syntrxFactory(2), 0), sx.quadName(core.defaultPreset("dthing"), 1)],
        ["C3", "MOD", "ST 2"], "pad labels per target");
})();

check.summary("syntrx");
