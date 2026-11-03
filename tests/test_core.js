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

function presetFor(patch) {
    var raw = merge(core.defaultPreset(), patch || {});
    var res = core.validatePreset(JSON.parse(JSON.stringify(raw)));
    check.eq(res.errors, [], "fixture preset is valid");
    return res.preset;
}

fixtures.cases.forEach(function (c) {
    var state = core.createState(presetFor(c.preset));
    c.steps.forEach(function (step, i) {
        var out = [];
        if (step["in"]) out = core.handleInput(state, step["in"]);
        else if (step.select !== undefined) { core.selectInstrument(state, step.select); return; }
        else if (step.tick !== undefined) out = core.tick(state, step.tick);
        check.eq(out.map(function (m) { return m.bytes; }), step.out, c.name + " / step " + (i + 1));
    });
});

// ---------------------------------------------------------------- validation at the boundary
(function () {
    check.eq(core.validatePreset({}).ok, false, "rejects a non-preset");
    check.eq(core.validatePreset({ format: "avobop.preset", version: 99 }).ok, false, "rejects a newer version");
    var res = core.validatePreset({ format: "avobop.preset", version: 1, global: { autoChannel: 40 },
        instruments: core.defaultPreset().instruments.map(function (inst, i) {
            if (i === 4) inst.machine = "BD HARD";
            if (i === 0) inst.mods[0].dest = "made.up";
            if (i === 1) inst.chromaticNote = 80;
            return inst;
        }) });
    check.eq(res.ok, true, "partially bad preset still loads");
    check.eq(res.errors.length, 4, "four field errors reported: " + res.errors.join("; "));
    check.eq(res.preset.global.autoChannel, 14, "bad channel falls back to default");
    check.eq(res.preset.instruments[4].machine, "", "BD machine refused on the BT track");
    check.eq(res.preset.instruments[0].mods[0].enabled, false, "unknown destination disables the slot");
    var round = core.validatePreset(JSON.parse(JSON.stringify(core.defaultPreset())));
    check.eq(round.errors, [], "default preset round-trips without errors");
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
    core.handleInput(state, [145, 37, 100]);
    var off = core.allNotesOff(state);
    check.eq(off.map(function (m) { return m.bytes; }), [[141, 0, 0]], "panic closes the sounding Rytm note once");
    check.eq(core.handleInput(state, [128, 36, 0]).length, 0, "late note-off after panic is silent");
    core.handleInput(state, [144, 36, 100]);
    var swap = core.loadPreset(state, core.defaultPreset());
    check.eq(swap.length, 1, "loading a preset closes held notes");
    check.eq(core.selectInstrument(state, 12), false, "selection out of range refused");
})();

// ---------------------------------------------------------------- labels and destinations
(function () {
    check.eq(core.noteName(0), "C0", "Elektron note 0 = C0");
    check.eq(core.noteName(59), "B4", "note 59 = B4");
    var p = core.defaultPreset();
    check.eq(core.slotSummary(p, 0, 0), "Pressure > Filter Cutoff", "slot summary");
    check.eq(core.slotSummary(p, 0, 3), "Off", "empty slot summary");
    p.instruments[8].machine = "CH METALLIC";
    var synth = core.destinations(p, 8, "").filter(function (d) { return d.category === "Synth"; });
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
