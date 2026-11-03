// Runs the GENERATED device scripts (m4l/device/*.js) in node with tests/max_stubs.js: the panel's MIDI path, clicks,
// Live-parameter echo, persistence, SPLIT routing, the editor round trip and the Out helper. Prints failures + summary.
"use strict";
const path = require("path");
const { load } = require("./max_stubs");
const check = require("./check.js");
const core = require("../m4l/js/core.js");

const DEV = path.join(__dirname, "..", "m4l", "device");
const HOME = "/Users/tester";
const FILEPATH = HOME + "/Music/User Library/Presets/MIDI Effects/Max MIDI Effect/AVO BOP/AVO BOP.amxd";

/** A panel whose "setparam" outputs are answered like the hidden Live objects do (value echoed as "param"). */
function panel(files) {
    const dev = load(path.join(DEV, "avobop_panel.js"), { width: 760, height: 169, filepath: FILEPATH, files });
    dev.pump = function () {
        for (let guard = 0; guard < 20; guard++) {
            const pending = dev.out.filter(o => o[1] === "setparam" && !o.done);
            if (!pending.length) return;
            pending.forEach(o => { o.done = true; dev.send("param", o[2], o[3]); });
        }
    };
    dev.take = function (kind) {
        const got = dev.out.filter(o => o[1] === kind && !o.taken);
        got.forEach(o => { o.taken = true; });
        return got.map(o => o.slice(2));
    };
    dev.bytes = function () {
        for (let i = 2; i < arguments.length + 2; i++) dev.send("byte", arguments[i - 2]);
        dev.pump();
    };
    dev.click = function (id, arg, mods) {
        dev.paint();
        const h = dev.ctx.hits.filter(x => x.id === id && (arg === undefined || JSON.stringify(x.arg) === JSON.stringify(arg)))[0];
        if (!h) throw new Error("no hit " + id + " " + arg);
        const m = mods || {};
        dev.ctx.onclick(h.x + h.w / 2, h.y + h.h / 2, m.button || 1, m.cmd || 0, m.shift || 0, 0, m.option || 0, m.ctrl || 0);
        dev.pump();
    };
    dev.send("bang");
    dev.pump();
    return dev;
}

// ---------------------------------------------------------------- startup and the MIDI path
(function () {
    const dev = panel();
    check.eq(dev.ctx.ui.ready, true, "bang makes the panel ready");
    check.eq(dev.out.filter(o => o[1] === "setparam").length, 12, "startup pushes instrument, trigger mode and note of pads A-D");
    dev.take("midi");
    dev.bytes(0x90, 36, 100);
    check.eq(dev.take("midi"), [[176, 80, 100], [157, 0, 100]], "quadrant A hit -> amp decay CC + BD trig on AUTO ch 14");
    check.eq(Date.now() - dev.ctx.ui.quadInAt[0] < 1000 && dev.ctx.ui.quadInAt[1] < 0, true, "quadrant A lights up, B does not");
    dev.bytes(0x92, 42, 70);
    check.eq(dev.take("midi"), [[184, 80, 70], [157, 8, 70]], "quadrant C (ch 3) plays its own instrument, CH");
    check.eq(Date.now() - dev.ctx.ui.quadInAt[2] < 1000, true, "quadrant C lights up");
    dev.bytes(0x82, 42, 0);
    check.eq(dev.take("midi"), [[141, 8, 0]], "C releases on its own");
    dev.bytes(0x80, 36, 0);
    check.eq(dev.take("midi"), [[141, 0, 0]], "release -> note-off");
    dev.bytes(0xF8, 0xB0, 20, 0xF8, 64, 21, 30);   // realtime bytes inside a message, then running status
    check.eq(dev.take("midi"), [[176, 74, 64], [176, 75, 30]], "byte assembler: realtime + running status");
    dev.send("active", 0);
    dev.bytes(0x90, 36, 100);
    check.eq(dev.take("midi"), [], "device off: nothing is sent");
})();

// ---------------------------------------------------------------- clicks and Live parameters
(function () {
    const dev = panel();
    dev.click("quad", 1);
    check.eq(dev.ctx.preset.selected, 1, "clicking quadrant B selects it for editing");
    dev.click("inst", 3);
    check.eq(dev.ctx.preset.quadrants.map(q => q.instrument), [0, 3, 8, 9], "clicking CP assigns it to B only (Pad B Instrument)");
    dev.take("midi");
    dev.bytes(0x91, 40, 64);
    check.eq(dev.take("midi"), [[179, 80, 64], [157, 3, 64]], "B now plays CP (note 3), its CC on ch 4");
    dev.bytes(0x81, 40, 0);
    check.eq(dev.take("midi"), [[141, 3, 0]], "B releases CP");
    dev.bytes(0x90, 36, 64);
    check.eq(dev.take("midi"), [[176, 80, 64], [157, 0, 64]], "A still plays BD");
    dev.bytes(0x80, 36, 0);
    dev.click("quad", 0);
    check.eq(dev.ctx.quad().instrument, 0, "switching back to A shows A's own settings at once");
    dev.click("inst", 5, { ctrl: 1 });
    check.eq([dev.ctx.preset.quadrants[0].instrument, dev.ctx.ui.overlay], [5, "note"], "right-click assigns LT to A and opens its note editor");
    dev.click("trigmode", 1);
    check.eq(dev.ctx.preset.quadrants[0].triggerMode, "chromatic", "CHROMATIC via the Pad A Trigger parameter");
    dev.click("notekey", 40);
    check.eq(dev.ctx.preset.quadrants[0].chromaticNote, 40, "keyboard sets the Pad A Chromatic Note parameter");
    check.eq(dev.ctx.preset.quadrants[1].triggerMode, "normal", "B keeps its own trigger mode");
    dev.take("midi");
    dev.bytes(0x90, 36, 99);
    check.eq(dev.take("midi").pop(), [157, 40, 99], "A plays chromatic note 40 on AUTO");
    dev.bytes(0x80, 36, 0);
    dev.click("noteclose", 0);
    check.eq(dev.ctx.ui.overlay, null, "DONE closes the note editor");
    dev.click("trigmode", 0);
    dev.click("notestep", 1);
    check.eq(dev.ctx.preset.quadrants[0].triggerNote, 6, "normal note steps from LT's track note (5) to an explicit 6");
    dev.click("quad", 2, { ctrl: 1 });
    dev.click("noteauto", 0);
    check.eq(dev.ctx.preset.quadrants[2].triggerNote, -1, "TRACK NOTE returns C to its instrument's own note");
    dev.click("noteclose", 0);
    dev.paint();
    const inch = dev.ctx.hits.filter(h => h.id === "inch")[0];
    dev.ctx.onwheel(inch.x + 2, inch.y + 2, 0, 1);
    check.eq(dev.ctx.preset.quadrants[2].channel, 4, "wheel on the strip changes C's input channel");
    dev.click("moddepth", 0);
    check.eq(dev.ctx.engine.macros[0].on, false, "depth readout click toggles the Mod 1 On parameter");
    dev.send("param", "mdep1", 50);
    check.eq(dev.ctx.engine.macros[1].depth, 0.5, "Mod 2 Depth automation reaches the engine");
    dev.click("modtoggle", 3);
    check.eq(dev.take("openeditor"), [["slot"]], "switching on an empty slot opens the editor on it");
})();

// ---------------------------------------------------------------- an edit while a note is held does not cut it
(function () {
    const dev = panel();
    dev.bytes(0x90, 36, 100);
    dev.take("midi");
    dev.send("edit", "quadrants.0.mods.0.dest", JSON.stringify("amp.reverbsend"));
    check.eq(dev.take("midi"), [], "no all-notes-off on a live edit");
    dev.bytes(0x80, 36, 0);
    check.eq(dev.take("midi"), [[141, 0, 0]], "the held note still ends normally");
})();

// ---------------------------------------------------------------- persistence
(function () {
    const dev = panel();
    dev.send("edit", "name", JSON.stringify("Live Set A"));
    dev.send("edit", "quadrants.2.mods.0.dest", "lfo.speed");   // quotes lost on the way: still accepted
    const blob = dev.ctx.getvalueof();
    const dev2 = panel();
    dev2.ctx.setvalueof(blob);
    check.eq([dev2.ctx.preset.name, dev2.ctx.preset.quadrants[2].mods[0].dest], ["Live Set A", "lfo.speed"],
        "the blob parameter restores the preset");
    dev.ctx.autosave();
    const saved = dev.files[HOME + "/Documents/AVO BOP/last-session.avobop.json"];
    check.eq(JSON.parse(saved).name, "Live Set A", "autosave writes ~/Documents/AVO BOP/last-session.avobop.json");
    const dev3 = panel({ [HOME + "/Documents/AVO BOP/last-session.avobop.json"]: saved });
    check.eq(dev3.ctx.preset.name, "Live Set A", "a new device restores the last session");
    dev.send("export", "Macintosh HD:/Users/tester/Desktop/set a");
    check.eq(JSON.parse(dev.files["Macintosh HD:/Users/tester/Desktop/set a.avobop.json"]).format, "avobop.preset", "export adds .avobop.json");
    const big = JSON.parse(saved);
    big.name = "Imported";
    dev2.files["/tmp/x.json"] = JSON.stringify(big);
    dev2.send("import", "/tmp/x.json");
    check.eq(dev2.ctx.preset.name, "Imported", "import replaces the preset");
    dev2.files["/tmp/bad.json"] = "{\"format\":\"other\"}";
    dev2.send("import", "/tmp/bad.json");
    check.eq([dev2.ctx.preset.name, dev2.ctx.ui.warn], ["Imported", true], "a foreign file is refused with a warning");
    dev2.files["/tmp/dthing.json"] = JSON.stringify(Object.assign(core.defaultPreset("dthing"), { name: "DT" }));
    dev2.send("import", "/tmp/dthing.json");
    check.eq([dev2.ctx.preset.name, dev2.ctx.preset.target], ["Imported", "rytm"], "a D-Thing preset is refused by AVO BOP");
})();

// ---------------------------------------------------------------- the same editor on a D-Thing preset (BOP mode)
(function () {
    const ed = load(path.join(DEV, "avobop_editor.js"), { width: 440, height: 430 });
    ed.send("editor", JSON.stringify({ preset: core.defaultPreset("dthing"), slot: 0, monitor: [], helpers: [] }));
    ["slot", "setup", "input", "preset", "monitor"].forEach(page => {
        ed.send("page", page);
        let ok = true;
        try { ed.paint(); } catch (e) { ok = String(e); }
        check.eq(ok, true, "D-Thing editor page " + page + " paints");
    });
    ed.send("page", "slot");
    ed.paint();
    const dests = ed.ctx.hits.filter(h => h.id === "dest").map(h => h.arg.value);
    check.eq(dests, ["dthing.length", "dthing.pattern", "dthing.clock"], "D-Thing editor lists only CC16-18");
    ed.send("page", "input");
    ed.paint();
    const step = ed.ctx.hits.filter(h => h.id === "num" && h.arg.path === "quadrants.1.instrument")[0];
    check.eq(!!step && step.arg.hi === 7, true, "INPUT page picks each quadrant's step (1-8)");
})();

// ---------------------------------------------------------------- SPLIT output and the duplicate guard
(function () {
    const dev = panel();
    dev.send("edit", "global.outputMode", JSON.stringify("split"));
    dev.send("midito", "Elektron Analog Rytm MKII", "Ch. 14");
    dev.take("midi"); dev.take("split");
    dev.bytes(0x90, 36, 100);
    check.eq(dev.take("midi"), [], "SPLIT + MIDI To = Rytm: the track's own output is muted (no duplicate)");
    check.eq(dev.take("split"), [[1, 176, 80, 100], [14, 157, 0, 100]], "SPLIT sends every message to its channel's helper");
    check.eq(dev.ctx.outStatus().warn, true, "missing helpers are reported");
    dev.send("hello", 1); dev.send("hello", 14);
    dev.send("midito", "No Output", "");
    check.eq(dev.ctx.outStatus(), { warn: false, text: "SPLIT · Out ch 1,14" }, "helpers seen, no warning");
    dev.bytes(0x80, 36, 0);
    check.eq(dev.take("midi"), [[141, 0, 0]], "MIDI To not the Rytm: output kept for recording");
    dev.send("edit", "global.outputMode", JSON.stringify("direct"));
    dev.send("midito", "Elektron Analog Rytm MKII", "Ch. 3");
    check.eq(dev.ctx.outStatus().warn, true, "DIRECT on a channel other than AUTO warns");
})();

// ---------------------------------------------------------------- connection status
(function () {
    const dev = panel();
    check.eq(dev.ctx.bopStatus().ok, null, "no port list yet = unknown");
    ["clear", ["append", "Fireface UCX II"], "done"].forEach(a => dev.send.apply(null, ["inports"].concat(a)));
    check.eq(dev.ctx.bopStatus().ok, false, "port list without a BopPad");
    ["clear", ["append", "BopPad"], "done"].forEach(a => dev.send.apply(null, ["inports"].concat(a)));
    dev.send("midifrom", "BopPad");
    check.eq(dev.ctx.bopStatus().ok, true, "BopPad port + MIDI From");
})();

// ---------------------------------------------------------------- editor window round trip
(function () {
    const dev = panel();
    const ed = load(path.join(DEV, "avobop_editor.js"), { width: 440, height: 430 });
    const json = dev.take("editor").pop()[0];
    ed.send("editor", json);
    ed.paint();
    const hitOf = (id, test) => ed.ctx.hits.filter(h => h.id === id && test(h.arg))[0];
    ed.send("text", "reverb", "send");
    ed.paint();
    const rev = hitOf("dest", a => a.value === "amp.reverbsend");
    check.eq(!!rev, true, "search 'reverb send' lists the Reverb Send destination");
    ed.ctx.onclick(rev.x + 2, rev.y + 2, 1, 0, 0);
    const sent = ed.out.pop();
    check.eq(sent, [0, "edit", "quadrants.0.mods.0.dest", "\"amp.reverbsend\""], "clicking it sends a validated-edit request");
    dev.send.apply(null, sent.slice(1));
    check.eq(dev.ctx.preset.quadrants[0].mods[0].dest, "amp.reverbsend", "panel applies the edit");
    dev.send("edit", "quadrants.0.mods.0.min", "999999");
    check.eq([dev.ctx.preset.quadrants[0].mods[0].min, dev.ctx.ui.warn], [0, true], "out-of-range edit refused");
    ["slot", "setup", "input", "preset", "monitor"].forEach(page => {
        ed.ctx.curPage = page;
        dev.ctx.sendEditor();
        ed.send("editor", dev.take("editor").pop()[0]);
        let ok = true;
        try { ed.paint(); } catch (e) { ok = String(e); }
        check.eq(ok, true, "editor page " + page + " paints");
    });
    ed.send("page", "setup");
    ed.paint();
    const split = hitOf("set", a => a.path === "global.outputMode" && a.value === "split");
    check.eq(!!split, true, "SETUP offers SPLIT");
    const num = hitOf("num", a => a.path === "global.autoChannel");
    ed.ctx.onclick(num.x + 2, num.y + 2, 1, 0, 0);
    ed.ctx.ondrag(num.x + 2, num.y + 2 - 8, 1, 0, 0);
    check.eq(ed.out.pop(), [0, "edit", "global.autoChannel", "16"], "dragging a number up raises it (clamped to 16)");
})();

// ---------------------------------------------------------------- paint + Out helper
(function () {
    const dev = panel();
    const g = dev.paint();
    ["AVO BOP", "A", "B", "C", "D", "OH", "CB", "PAD A MODS", "PAD A › BD", "MOD 1", "Pressure > Filter Cutoff", "Radius > Filter Resonance", "Velocity > Amp Decay", "Off",
        "PRESET", "Default", "SETUP", "EDIT", "EXPORT"].forEach(t => check.eq(g.texts.indexOf(t) >= 0, true, "panel shows " + t));
    const out = load(path.join(DEV, "avobop_out_panel.js"), { width: 150, height: 169 });
    out.send("channel", 5);
    out.send("midito", "Elektron Analog Rytm MKII", "Ch. 5");
    check.eq(out.ctx.status(), [true, "Rytm · ch 5"], "Out helper: MIDI To matches its channel");
    out.send("midito", "Elektron Analog Rytm MKII", "Ch. 2");
    check.eq(out.ctx.status()[0], false, "Out helper: channel mismatch warns");
    out.paint();
    const route = require(path.join(DEV, "avobop_route.js"));
    check.eq(route.routeName(['{"output_routing_type":{"display_name":"Elektron Analog Rytm MKII","identifier":3}}']),
        "Elektron Analog Rytm MKII", "route.js reads display_name");
})();

// ---------------------------------------------------------------- BopPad link (AVO BOP Link over udpsend/udpreceive)
(function () {
    const pad = require("../m4l/js/boppad.js");
    const dev = panel();
    const sysex = () => {                       // fragments back into whole messages
        const whole = [];
        let cur = [];
        dev.take("link").forEach(o => { cur = cur.concat(o.slice(1)); if (cur[cur.length - 1] === 0xF7) { whole.push(cur); cur = []; } });
        return whole;
    };
    const dump = fields => [0xF0].concat(pad.padPack([1, 0xC0].concat(fields.map(v => v & 0xFF), [0])), [0xF7]);
    check.eq(sysex(), [], "nothing is sent to the pad without the link");
    dev.send("link", "/status", 1, "BopPad");
    check.eq(sysex(), [pad.padRequestPresets()], "the link appearing reads the pad's presets");
    check.eq(dev.out.filter(o => o[1] === "link").every(o => o.length <= 123), true, "fragments stay at 120 bytes");
    check.eq(dev.ctx.linkUp(), true, "link is up after a status");

    // the pad's edit buffer: quadrant B on channel 7, pressure as channel pressure, radius on CC 74
    let f = pad.padTemplate(0);
    f = pad.padApply(f, pad.padChanges(f, "channel", 1, 0, 7));
    f = pad.padApply(f, [[pad.padModField(0, 1, "type"), pad.PAD_TYPE.chanpressure], [pad.padModField(0, 1, "source"), 2],
        [pad.padModField(0, 2, "type"), 74], [pad.padModField(0, 2, "source"), 6]]);
    dev.send.apply(null, ["link", "/sysex"].concat(dump(f)));
    const input = dev.ctx.preset.global.input;
    check.eq([input.pressure, input.radius, input.initialRadius], [{ type: "chanpressure" }, { type: "cc", cc: 74 },
        { type: "none" }], "FOLLOW PAD: the input profile reads the pad's modlines");
    check.eq(dev.ctx.preset.quadrants[1].channel, 7, "FOLLOW PAD: quadrant B listens on the pad's channel");
    dev.take("midi");
    dev.bytes(0x96, 40, 90);
    check.eq(dev.take("midi").length > 0, true, "a hit on channel 7 now plays quadrant B");
    for (let s = 1; s <= 4; s++) {                // the link fragments replies too
        const d = dump(pad.padTemplate(s));
        for (let i = 0; i < d.length; i += 120) dev.send.apply(null, ["link", "/sysex"].concat(d.slice(i, i + 120)));
    }
    check.eq(dev.ctx.pad.slots.map(x => x[0]), [1, 2, 3, 4], "the next four dumps are slots 1-4");
    check.eq(dev.ctx.pad.expect, 0, "the read is complete");

    // editor controls: a live edit, storing, matching
    dev.send("edit", "@pad.set", JSON.stringify({ what: "note", q: 2, n: 0, value: 38 }));
    check.eq(sysex(), [pad.padEditMessage(pad.padNoteField(2, 0), 38)], "a pad edit goes out live (0x21)");
    dev.send("edit", "@pad.dest", "3");
    dev.send("edit", "@pad.store", "0");
    const stored = sysex();
    check.eq(stored.length === 1 && stored[0].length === 531 && pad.padUnpack(stored[0].slice(10, 530))[3], 3,
        "SEND TO BOPPAD stores the edit buffer in the destination slot");
    dev.send("edit", "@pad.load", "2");
    check.eq(pad.padUnpack(sysex()[0].slice(10, 530))[3], 0, "loading a slot puts it in the edit buffer (preset_num 0)");
    dev.send("edit", "@pad.follow", "false");
    dev.send("edit", "global.input.pressure", JSON.stringify({ type: "cc", cc: 20 }));
    dev.send("edit", "@pad.match", "0");
    const after = pad.padToInput(dev.ctx.pad.fields).input.pressure;
    check.eq(after, { type: "cc", cc: 20 }, "MATCH PAD TO AVO writes the input profile into the pad");
    check.eq(sysex().length > 0, true, "matching sends the changed fields live");

    // the link going quiet
    dev.ctx.pad.statusAt -= 10000;
    check.eq(dev.ctx.linkUp(), false, "no status for a while = no link");
    dev.send("edit", "@pad.read", "0");
    check.eq(sysex(), [], "reading without a link sends nothing");

    // the editor draws the page from the panel's state
    const ed = load(path.join(DEV, "avobop_editor.js"), { width: 440, height: 430 });
    dev.ctx.sendEditor();
    ed.send("editor", dev.out.filter(o => o[1] === "editor").pop()[2]);
    ed.send("page", "boppad");
    const g = ed.paint();
    ["Quadrants", "Device Settings", "SEND TO BOPPAD", "MIDI Channel", "Strike Density", "Note", "CC", "Pressure", "D4 · 50"]
        .forEach(t => check.eq(g.texts.indexOf(t) >= 0, true, "BOPPAD page shows " + t));
    const noteHit = ed.ctx.hits.filter(h => h.id === "num" && h.arg.pad && h.arg.pad.what === "note")[0];
    ed.ctx.onwheel(noteHit.x + 2, noteHit.y + 2, 0, 1, 0, 0);
    check.eq(JSON.parse(ed.out.pop()[3]), { what: "note", q: 0, n: 0, value: 49 }, "the wheel on a note cell sends @pad.set");
})();

check.summary("devices");
