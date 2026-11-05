// render_preview.js — draws the device panels in a few states to build/preview-*.svg (+ .png via Quick Look when
// available), so the jsui faces can be looked at without Max. Usage: node tests/render_preview.js
"use strict";
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const { load } = require("./max_stubs");
const core = require("../m4l/js/core.js");
const pad = require("../m4l/js/boppad.js");

const ROOT = path.dirname(__dirname);
const DEV = path.join(ROOT, "m4l", "device");
const OUT = path.join(ROOT, "build");
const ZOOM = 2;
fs.mkdirSync(OUT, { recursive: true });

/** Writes one SVG and, through qlmanage + sips, a cropped PNG (Quick Look thumbnails are square). */
function write(name, dev, w, h) {
    const side = Math.max(w, h);
    dev.g.canvas = [side, side];
    const svg = path.join(OUT, `preview-${name}.svg`);
    fs.writeFileSync(svg, dev.paint().svg());
    try {
        execFileSync("qlmanage", ["-t", "-s", String(side * ZOOM), "-o", OUT, svg], { stdio: "ignore" });
        execFileSync("sips", ["-c", String((h + 2) * ZOOM), String(w * ZOOM), `${svg}.png`, "--out",
            path.join(OUT, `preview-${name}.png`)], { stdio: "ignore" });
        fs.unlinkSync(`${svg}.png`);
    } catch (e) {
        // Quick Look unavailable: the SVG is still written
    }
    console.log(svg);
}

function panel(setup) {
    const dev = load(path.join(DEV, "avobop_panel.js"), { width: 760, height: 169 });
    dev.send("bang");
    dev.out.filter(o => o[1] === "setparam").forEach(o => dev.send("param", o[2], o[3]));
    dev.send("midito", "Elektron Analog Rytm MKII", "Ch. 14");
    dev.send("midifrom", "BopPad");
    ["clear", ["append", "BopPad"], "done"].forEach(a => dev.send.apply(null, ["inports"].concat(a)));
    setup(dev);
    return dev;
}

function bytes(dev, list) { list.forEach(b => dev.send("byte", b)); }

write("panel-idle", panel(() => {}), 760, 169);
write("panel-playing", panel(dev => {
    dev.send("edit", "selected", "1");
    dev.send("param", "inst1", 3);
    dev.send("param", "trig2", 1);
    dev.send("param", "note2", 40);
    bytes(dev, [0x91, 36, 110, 0xB1, 20, 90, 0xB1, 21, 40]);
    dev.send("param", "mdep2", 60);
}), 760, 169);
write("panel-chromatic", panel(dev => {
    dev.send("edit", "selected", "2");
    dev.send("param", "trig2", 1);
    dev.send("param", "note2", 40);
    dev.ctx.ui.overlay = "note";
    dev.ctx.ui.octave = 3;
}), 760, 169);
write("panel-split-warning", panel(dev => {
    dev.send("edit", "global.outputMode", JSON.stringify("split"));
    dev.send("edit", "global.trackChannels.0", "0");
    bytes(dev, [0x90, 36, 100]);
}), 760, 169);

/** AVO BOP Link up and the pad's edit buffer = AVO BOP's defaults, named like the BopPad Editor screenshot. */
function linked(dev) {
    dev.send("link", "/status", 1, "BopPad");
    let f = pad.padFromInput(pad.padTemplate(0), core.defaultPreset());
    f = pad.padApply(f, pad.padChanges(f, "name", 0, 0, "Hello Rytm"));
    const raw = [1, 0xC0].concat(f.map(v => v & 0xFF), [0]);
    dev.send.apply(null, ["link", "/sysex", 0xF0].concat(pad.padPack(raw), [0xF7]));
    dev.send("edit", "@pad.quad", "1");
}

write("panel-linked", panel(linked), 760, 169);

function editor(pageName, setup) {
    const p = panel(setup || (() => {}));
    const ed = load(path.join(DEV, "avobop_editor.js"), { width: 440, height: 430 });
    p.ctx.sendEditor();
    ed.send("editor", p.out.filter(o => o[1] === "editor").pop()[2]);
    ed.send("page", pageName);
    return ed;
}

["slot", "setup", "input", "preset", "monitor"].forEach(name => write("editor-" + name, editor(name), 440, 430));
write("editor-boppad", editor("boppad", linked), 440, 430);
write("editor-boppad-offline", editor("boppad"), 440, 430);

// the same editor in the D-Thing device's BOP mode: quadrant A's Pressure on Clock Mult
["slot", "setup", "input"].forEach(name => {
    const preset = core.defaultPreset("dthing");
    Object.assign(preset.quadrants[0].mods[0], { enabled: true, source: "pressure", dest: "dthing.clock", max: 6 });
    const ed = load(path.join(DEV, "avobop_editor.js"), { width: 440, height: 430 });
    ed.send("editor", JSON.stringify({ preset: preset, slot: 0, monitor: [], helpers: [] }));
    ed.send("page", name);
    write("editor-dthing-" + name, ed, 440, 430);
});

// SYNTRX II tab: pads A and C held (velocity envelope on X, pressure on Y), then pad B's note overlay
function syntrx(dev) {
    dev.send("edit", "@device", JSON.stringify("syntrx"));
    dev.send("midito", "DOREMiDi", "Ch. 1");
    bytes(dev, [0x90, 36, 120, 0xB0, 20, 100, 0x92, 36, 70, 0xB2, 20, 60]);
}
write("panel-syntrx", panel(syntrx), 760, 169);
write("panel-syntrx-note", panel(dev => {
    syntrx(dev);
    dev.send("edit", "selected", "1");
    dev.ctx.openNotes();
}), 760, 169);
write("panel-dthing", panel(dev => dev.send("edit", "@device", JSON.stringify("dthing"))), 760, 169);
["slot", "setup", "preset"].forEach(name => write("editor-syntrx-" + name, editor(name, syntrx), 440, 430));

const out = load(path.join(DEV, "avobop_out_panel.js"), { width: 150, height: 169 });
out.send("channel", 2);
out.send("midito", "Elektron Analog Rytm MKII", "Ch. 2");
write("out-helper", out, 150, 169);
