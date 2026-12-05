// Runs shared/fixtures/mapping.json and the unit checks of m4l/js/core.js. Prints failures and one summary line.
var core = require("../m4l/js/core.js");
var fixtures = require("../shared/fixtures/mapping.json");
var check = require("./check.js");

function merge(target, patch) {
    for (var key in patch) {
        if (!patch.hasOwnProperty(key)) continue;
        var v = patch[key];
        if (v !== null && typeof v === "object" && !(v instanceof Array) && typeof target[key] === "object" && target[key] !== null) {
            merge(target[key], v);
        } else target[key] = v;
    }
    return target;
}

function presetFor(patch, target) {
    var raw = merge(core.defaultPreset(target), patch || {});
    var res = core.validatePreset(JSON.parse(JSON.stringify(raw)));
    check.eq(res.errors, [], "fixture preset is valid");
    return res.preset;
}

fixtures.cases.forEach(function (c) {
    var state = core.createState(presetFor(c.preset, c.target));
    c.steps.forEach(function (step, i) {
        var out = [];
        if (step["in"]) out = core.handleInput(state, step["in"]);
        else if (step.select !== undefined) { core.selectQuadrant(state, step.select); return; }
        else if (step.assign !== undefined) { core.assignInstrument(state, step.assign[0], step.assign[1]); return; }
        else if (step.tick !== undefined) out = core.tick(state, step.tick);
        check.eq(out.map(function (m) { return m.bytes; }), step.out, c.name + " / step " + (i + 1));
    });
});

// ---------------------------------------------------------------- validation at the boundary
(function () {
    check.eq(core.validatePreset({}).ok, false, "rejects a non-preset");
    check.eq(core.validatePreset({ format: "avobop.preset", version: 99 }).ok, false, "rejects a newer version");
    var bad = core.defaultPreset();
    bad.global.autoChannel = 40;
    bad.instruments[4].machine = "BD HARD";
    bad.quadrants[0].mods[0].dest = "made.up";
    bad.quadrants[1].chromaticNote = 80;
    bad.quadrants[2].instrument = 12;
    var res = core.validatePreset(bad);
    check.eq(res.ok, true, "partially bad preset still loads");
    check.eq(res.errors.length, 5, "five field errors reported: " + res.errors.join("; "));
    check.eq(res.preset.global.autoChannel, 14, "bad channel falls back to default");
    check.eq(res.preset.instruments[4].machine, "", "BD machine refused on the BT track");
    check.eq(res.preset.quadrants[0].mods[0].enabled, false, "unknown destination disables the slot");
    check.eq(res.preset.quadrants[2].instrument, 8, "bad instrument index falls back to the quadrant default");
    var v1 = { format: "avobop.preset", version: 1, name: "Old", selected: 3,
        instruments: core.INSTRUMENTS.map(function (id, i) {
            return { id: id, machine: "", triggerMode: i === 3 ? "chromatic" : "normal", triggerNote: i, chromaticNote: 44,
                mods: [{ enabled: true, source: "radius", dest: "lfo.speed" }] };
        }) };
    var mig = core.validatePreset(v1);
    check.eq([mig.ok, mig.preset.version, mig.preset.target, mig.preset.name], [true, 3, "rytm", "Old"],
        "version 1 preset migrates to version 3, playing the Rytm");
    check.eq([mig.preset.quadrants[0].instrument, mig.preset.quadrants[0].triggerMode, mig.preset.quadrants[0].chromaticNote,
        mig.preset.quadrants[0].mods[0].dest], [3, "chromatic", 44, "lfo.speed"], "quadrant A takes the v1 selected instrument's settings");
    check.eq(mig.preset.quadrants[1].instrument, 1, "other quadrants keep their default instruments");
    var round = core.validatePreset(JSON.parse(JSON.stringify(core.defaultPreset())));
    check.eq(round.errors, [], "default preset round-trips without errors");
})();

// ---------------------------------------------------------------- D-Thing target
(function () {
    var dt = core.defaultPreset("dthing");
    check.eq([dt.target, dt.instruments.length, dt.global.autoChannel, dt.quadrants.map(function (q) { return q.instrument; })],
        ["dthing", 8, 1, [0, 1, 2, 3]], "D-Thing default: 8 steps, channel 1, quadrants A-D = steps 1-4");
    check.eq(dt.quadrants[0].mods.every(function (m) { return !m.enabled; }), true, "D-Thing default sends no CCs");
    check.eq(core.validatePreset(JSON.parse(JSON.stringify(dt))).errors, [], "D-Thing default round-trips");
    var v2 = JSON.parse(JSON.stringify(core.defaultPreset()));
    v2.version = 2;
    delete v2.target;
    check.eq(core.validatePreset(v2).preset.target, "rytm", "a version 2 preset (no target) plays the Rytm");
    check.eq(core.validatePreset({ format: "avobop.preset", version: 3, target: "tr8" }).ok, false, "unknown target refused");
    var bad = core.defaultPreset("dthing");
    bad.quadrants[0].mods[0].dest = "filter.cutoff";
    bad.quadrants[1].triggerMode = "chromatic";
    bad.quadrants[2].instrument = 8;
    var res = core.validatePreset(bad);
    check.eq(res.errors.length, 3, "Rytm destination, chromatic mode and step 9 refused on the D-Thing: " + res.errors.join("; "));
    check.eq(core.destinations(dt, 0, "").map(function (d) { return d.id; }), ["dthing.length", "dthing.pattern", "dthing.clock"],
        "D-Thing destinations are CC16-18 only");
    check.eq(core.encodeValue({ type: "band", cc: 16, step: 16 }, 3, 7), [178, 16, 112], "band 7 -> CC16 value 112");
    var picked = core.applyEdit(dt, "quadrants.0.mods.0.dest", "dthing.clock").preset.quadrants[0].mods[0];
    check.eq([picked.min, picked.max, picked.base], [0, 6, 6], "choosing Clock Mult pulls the 0-127 window inside its 7 options");
})();

// ---------------------------------------------------------------- shaping
(function () {
    var slot = core.defaultSlot("pressure", "filter.cutoff"), macro = { on: true, depth: 1, lo: 0, hi: 1 };
    check.eq(core.shapeValue(slot, macro, 0.5), 64, "linear midpoint");
    slot.invert = true;
    check.eq(core.shapeValue(slot, macro, 1), 0, "invert");
    slot.invert = false; slot.curve = "exp";
    check.eq(core.shapeValue(slot, macro, 0.5), 32, "exp curve");
    slot.curve = "linear"; slot.min = 20; slot.max = 100;
    check.eq(core.shapeValue(slot, macro, 1), 100, "max bound");
    check.eq(core.shapeValue(slot, macro, 0), 20, "min bound");
    slot.min = 0; slot.max = 127; slot.gain = 2;
    check.eq(core.shapeValue(slot, macro, 0.75), 127, "gain clips at the top");
    slot.gain = 1;
    check.eq(core.shapeValue(slot, { on: true, depth: 0.5, lo: 0, hi: 1 }, 1), 64, "macro depth halves");
    check.eq(core.shapeValue(slot, { on: true, depth: 1, lo: 0.5, hi: 1 }, 0), 64, "macro window lifts the floor");
    slot.min = 100; slot.max = 0;
    check.eq(core.shapeValue(slot, macro, 1), 0, "min above max inverts the range");
})();

// ---------------------------------------------------------------- macros, panic, preset swap
(function () {
    var state = core.createState(core.defaultPreset());
    state.macros[0].on = false;
    check.eq(core.handleInput(state, [176, 20, 90]).length, 0, "macro off silences slot 1");
    core.handleInput(state, [144, 36, 100]);
    core.handleInput(state, [144, 37, 100]);   // a second note on quadrant A: the same Rytm note
    var off = core.allNotesOff(state);
    check.eq(off.map(function (m) { return m.bytes; }), [[141, 0, 0]], "panic closes the sounding Rytm note once");
    check.eq(core.handleInput(state, [128, 36, 0]).length, 0, "late note-off after panic is silent");
    core.handleInput(state, [144, 36, 100]);
    var swap = core.loadPreset(state, core.defaultPreset());
    check.eq(swap.length, 1, "loading a preset closes held notes");
    check.eq(core.selectQuadrant(state, 4), false, "quadrant out of range refused");
    check.eq(core.assignInstrument(state, 0, 12), false, "instrument out of range refused");
    check.eq(core.assignInstrument(state, 0, 5), true, "assignment accepted");
    check.eq(core.triggerTarget(state.preset, 0), { ch: 14, note: 5 }, "AUTO trigger note follows the new instrument (LT = 5)");
    var r = core.routeInput(state, [146, 50, 90]);
    check.eq(r.quad, 2, "routeInput reports the quadrant that played (C, ch 3)");
})();

// ---------------------------------------------------------------- labels and destinations
(function () {
    check.eq(core.noteName(0), "C0", "Elektron note 0 = C0");
    check.eq(core.noteName(59), "B4", "note 59 = B4");
    var p = core.defaultPreset();
    check.eq(core.slotSummary(p, 0, 0), "Pressure > Filter Cutoff", "slot summary");
    check.eq(core.slotSummary(p, 0, 3), "Off", "empty slot summary");
    p.instruments[8].machine = "CH METALLIC";
    var synth = core.destinations(p, 2, "").filter(function (d) { return d.category === "Synth"; });
    check.eq(synth.map(function (d) { return d.label; }), ["LEV (Synth 1)", "TUN (Synth 2)", "DEC (Synth 3)"],
        "machine hides its unused synth slots");
    check.eq(core.destinations(p, 0, "reverb").length > 3, true, "search finds reverb parameters");
})();

// ---------------------------------------------------------------- database integrity
(function () {
    var ccs = {};
    core.DB.params.forEach(function (prm) {
        var e = prm.encoding;
        check.eq(["cc", "cc14"].indexOf(e.type) >= 0 && e.cc >= 0 && e.cc <= 119, true, prm.id + " has a valid CC");
        check.eq(prm.range[0] <= prm.range[1], true, prm.id + " range");
        var key = prm.scope + ":" + e.cc;
        check.eq(ccs[key], undefined, prm.id + " CC not shared with " + ccs[key]);
        ccs[key] = prm.id;
    });
    check.eq(ccs["track:15"] || ccs["track:105"], undefined, "machine id and LFO destination are excluded");
    check.eq(Object.keys(core.DB.trackMachines).length, 12, "machines listed for all 12 tracks");
})();

// ---------------------------------------------------------------- the shared default preset file is current
(function () {
    var file = require("../shared/presets/Default.avobop.json");
    check.eq(file, core.defaultPreset(), "shared/presets/Default.avobop.json matches defaultPreset() (node tools/export_default.js)");
})();

check.summary("core");
