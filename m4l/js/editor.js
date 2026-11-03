// editor.js — AVO BOP's floating editor window (jsui). It holds no state of its own: the device panel sends
// "editor <json>" after every change and this window draws it; every click becomes "edit <path> <json value>" back to
// the panel, which validates it with core.js (applyEdit) and answers with the new state. build_device.py prepends core.js.
// Other inputs: "page <name>" (the panel opens a page), "text <string>" (the search / name field, a [textedit]).
autowatch = 0;
inlets = 1;
outlets = 1;
mgraphics.init();
mgraphics.relative_coords = 0;
mgraphics.autofill = 0;

var EW = 440;
var EH = 430;
var LIST_ROWS = 9;
var DRAG_PX = 4;           // vertical pixels per step when dragging a number
var TEXT_X = 10, TEXT_Y = 54, TEXT_W = 210, TEXT_H = 20;   // where the patcher puts the [textedit] (on every page)
var PAGE_Y = 84;           // page content starts below the text strip
var PAGES = ["slot", "setup", "input", "preset", "monitor"];
var PAGE_LABELS = ["MOD", "SETUP", "INPUT", "PRESET", "MONITOR"];
var SOURCE_SHORT = ["OFF", "VEL", "PRES", "RAD", "INIT", "REL"];
var INPUT_TYPE_SHORT = { cc: "CC", chanpressure: "CH PR", polypressure: "POLY", pitchbend: "PB", none: "NONE" };
var INPUT_TYPE_LIST = ["cc", "chanpressure", "polypressure", "pitchbend", "none"];
var INPUT_NAMES = ["pressure", "radius", "initialRadius", "relativeRadius"];

var C = {
    bg: [0.095, 0.097, 0.103, 1], recess: [0.052, 0.054, 0.058, 1], edge: [0.24, 0.245, 0.26, 1],
    white: [0.94, 0.94, 0.95, 1], label: [0.80, 0.81, 0.83, 1], dim: [0.48, 0.50, 0.53, 1], faint: [0.30, 0.31, 0.33, 1],
    green: [0.36, 0.92, 0.52, 1], greenDim: [0.11, 0.27, 0.16, 1], amber: [1.0, 0.70, 0.22, 1], key: [0.19, 0.195, 0.205, 1]
};

var view = { preset: defaultPreset(), slot: 0, monitor: [], helpers: [], midiTo: null, midiToCh: null };
var curPage = "slot";
var query = "";
var category = "All";
var scroll = 0;
var hits = [];
var drag = null;

// ================================================================== inputs

function editor(json) {
    try { view = JSON.parse(String(json)); } catch (e) { return; }
    mgraphics.redraw();
}

function showPage(name) {
    if (PAGES.indexOf(String(name)) >= 0) curPage = String(name);
    mgraphics.redraw();
}

function anything() {
    var args = arrayfromargs(arguments);
    if (messagename === "page") showPage(args[0]);
    else if (messagename === "text") { query = args.join(" "); scroll = 0; mgraphics.redraw(); }
}

function loadbang() { outlet(0, "editorready"); }

function send(path, value) { outlet(0, "edit", path, JSON.stringify(value)); }

// ================================================================== drawing helpers

var g = mgraphics;

function color(c) { g.set_source_rgba(c[0], c[1], c[2], c[3]); }

function rect(x, y, w, h, c, r) {
    color(c);
    if (r) g.rectangle_rounded(x, y, w, h, r, r); else g.rectangle(x, y, w, h);
    g.fill();
}

function frameRect(x, y, w, h, c, r) {
    color(c);
    g.set_line_width(1);
    g.rectangle_rounded(x + 0.5, y + 0.5, w - 1, h - 1, r || 2, r || 2);
    g.stroke();
}

function txt(s, x, y, size, c, bold, align) {
    g.select_font_face(bold ? "Arial Bold" : "Arial");
    g.set_font_size(size);
    var w = g.text_measure(String(s))[0];
    color(c);
    g.move_to(align === 1 ? x - w / 2 : (align === 2 ? x - w : x), y);
    g.show_text(String(s));
    return w;
}

function fit(s, size, maxW) {
    g.select_font_face("Arial");
    g.set_font_size(size);
    var t = String(s);
    if (g.text_measure(t)[0] <= maxW) return t;
    while (t.length > 1 && g.text_measure(t + "…")[0] > maxW) t = t.substring(0, t.length - 1);
    return t + "…";
}

function hit(id, x, y, w, h, arg) { hits.push({ id: id, x: x, y: y, w: w, h: h, arg: arg }); }

/** Segmented control; each segment sends value list[i] to path. */
function segment(x, y, w, labels, sel, path, values) {
    var cw = w / labels.length, h = 16;
    rect(x, y, w, h, C.recess, 2);
    for (var i = 0; i < labels.length; i++) {
        if (i === sel) { rect(x + i * cw + 1, y + 1, cw - 2, h - 2, C.greenDim, 2); frameRect(x + i * cw + 1, y + 1, cw - 2, h - 2, C.green, 2); }
        txt(labels[i], x + i * cw + cw / 2, y + 11, 8, i === sel ? C.green : C.dim, true, 1);
        hit("set", x + i * cw, y, cw, h, { path: path, value: values[i] });
    }
}

/** A number box: drag vertically or use the wheel; shift = fine. fmt turns the value into its label. */
function number(label, x, y, w, value, path, lo, hi, step, fmt) {
    txt(label, x, y, 7, C.dim, true, 0);
    rect(x, y + 3, w, 17, C.recess, 2);
    frameRect(x, y + 3, w, 17, C.edge, 2);
    txt(fmt ? fmt(value) : value, x + w / 2, y + 15, 10, C.white, true, 1);
    hit("num", x, y + 3, w, 17, { path: path, value: value, lo: lo, hi: hi, step: step });
}

function toggle(label, x, y, on, path) {
    rect(x, y, 14, 14, on ? C.greenDim : C.recess, 2);
    frameRect(x, y, 14, 14, on ? C.green : C.edge, 2);
    if (on) rect(x + 4, y + 4, 6, 6, C.green, 1);
    txt(label, x + 20, y + 11, 9, on ? C.white : C.label, true, 0);
    hit("set", x, y, 20 + 8 * label.length, 14, { path: path, value: !on });
}

function button(label, x, y, w, id, arg, lit) {
    rect(x, y, w, 20, lit ? C.greenDim : C.key, 3);
    frameRect(x, y, w, 20, lit ? C.green : C.edge, 3);
    txt(label, x + w / 2, y + 14, 9, lit ? C.green : C.white, true, 1);
    hit(id, x, y, w, 20, arg);
}

function chName(ch) { return ch === 0 ? "OFF" : String(ch); }
function heading(s, y) { txt(s, 10, y, 8, C.dim, true, 0); rect(10, y + 4, EW - 20, 1, C.edge); }

// ================================================================== paint

function paint() {
    hits = [];
    rect(0, 0, EW, EH, C.bg);
    var p = view.preset, qd = p.quadrants[p.selected], inst = p.instruments[qd.instrument];
    txt(p.target === "dthing" ? "AVO BOP · D-THING" : "AVO BOP", 10, 18, 12, C.white, true, 0);
    txt("PAD " + qd.id + " › " + inst.id + (inst.machine ? " · " + inst.machine : "") + "  —  " + p.name, EW - 10, 18, 9, C.label, true, 2);
    var tw = (EW - 20) / PAGES.length;
    for (var i = 0; i < PAGES.length; i++) button(PAGE_LABELS[i], 10 + i * tw, 26, tw - 4, "page", PAGES[i], curPage === PAGES[i]);
    if (curPage !== "slot" && curPage !== "preset") txt("search / name field (MOD and PRESET pages)", TEXT_X + TEXT_W + 10, TEXT_Y + 14, 8, C.faint, false, 0);
    if (curPage === "slot") drawSlot(p, qd);
    else if (curPage === "setup") drawSetup(p, qd);
    else if (curPage === "input") drawInput(p);
    else if (curPage === "preset") drawPreset(p);
    else drawMonitor();
}

// ---------------------------------------------------------------- MOD page

function drawSlot(p, qd) {
    var s = view.slot, slot = qd.mods[s], base = "quadrants." + p.selected + ".mods." + s + ".";
    for (var k = 0; k < SLOTS; k++) button("MOD " + (k + 1), 230 + k * 51, TEXT_Y, 48, "slot", k, k === s);
    txt("SEARCH", TEXT_X, TEXT_Y - 2, 7, C.dim, true, 0);
    rect(TEXT_X, TEXT_Y, TEXT_W, TEXT_H, C.recess, 2);   // the [textedit] sits on top of this
    var y = PAGE_Y;
    toggle("ENABLED", 10, y, slot.enabled, base + "enabled");
    txt(fit(slotSummary(p, p.selected, s), 10, 210), 100, y + 11, 10, slot.enabled ? C.green : C.dim, true, 0);
    for (var q = 0; q < 4; q++) button(QUADRANTS[q], 330 + q * 26, y - 3, 24, "set", { path: "selected", value: q }, q === p.selected);
    y += 24;
    txt("SOURCE", 10, y, 7, C.dim, true, 0);
    segment(10, y + 4, EW - 20, SOURCE_SHORT, SOURCES.indexOf(slot.source), base + "source", SOURCES);
    y += 30;
    y = drawDestinations(p, slot, base, y);
    var top = slot.dest ? (resolveDest(p, p.selected, slot) || { range: [0, 127] }).range[1] : 127;
    var vfmt = valueFormat(slot.dest);
    number("MIN", 10, y, 60, slot.min, base + "min", 0, top, 1, vfmt);
    number("MAX", 76, y, 60, slot.max, base + "max", 0, top, 1, vfmt);
    number("GAIN", 142, y, 60, slot.gain, base + "gain", 0, 4, 0.05, function (v) { return v.toFixed(2) + "×"; });
    number("OFFSET", 208, y, 60, slot.offset, base + "offset", -1, 1, 0.05, function (v) { return (v >= 0 ? "+" : "") + v.toFixed(2); });
    number("SMOOTH", 274, y, 60, slot.smoothing, base + "smoothing", 0, 0.99, 0.05, function (v) { return Math.round(v * 100) + "%"; });
    var auto = slot.dest ? resolveDest(p, p.selected, { dest: slot.dest, channel: 0 }) : null;
    if (p.target === "dthing") txt("CH = D-Thing's", 340, y + 15, 8, C.dim, false, 0);   // one-channel unit
    else number("CHANNEL", 340, y, 90, slot.channel, base + "channel", 0, 16, 1, function (v) {
        return v === 0 ? "auto (" + (auto ? chName(auto.ch) : "-") + ")" : "ch " + v;
    });
    y += 34;
    txt("CURVE", 10, y, 7, C.dim, true, 0);
    segment(10, y + 4, 200, ["LINEAR", "EXP", "LOG", "S"], CURVES.indexOf(slot.curve), base + "curve", CURVES);
    toggle("INVERT", 226, y + 5, slot.invert, base + "invert");
    y += 30;
    txt("ON RELEASE", 10, y, 7, C.dim, true, 0);
    segment(10, y + 4, 260, ["HOLD LAST", "BASE VALUE", "ORIGINAL"], RELEASES.indexOf(slot.release), base + "release", RELEASES);
    number("BASE", 280, y - 3, 60, slot.base, base + "base", 0, top, 1, vfmt);
    txt(slot.release === "original" ? (slot.original === null ? "original unknown: holds" : "original " + slot.original) : "",
        350, y + 15, 8, slot.original === null ? C.amber : C.label, false, 0);
}

/** Number labels for a destination with named options (D-Thing bands: "×2", "Bounce"); null = plain numbers. */
function valueFormat(dest) {
    var labels = dest && PARAMS[dest] ? PARAMS[dest].labels : null;
    return labels ? function (v) { return labels[v] === undefined ? v : labels[v]; } : null;
}

function categories() {
    var seen = ["All"], db = targetOf(view.preset).db.params;
    for (var i = 0; i < db.length; i++) if (seen.indexOf(db[i].category) < 0) seen.push(db[i].category);
    return seen;
}

function drawDestinations(p, slot, base, y) {
    txt("DESTINATION", 10, y, 7, C.dim, true, 0);
    var cats = categories(), cx = 80, cy = y;
    for (var c = 0; c < cats.length; c++) {
        var w = 8 + cats[c].length * 5.2;
        if (cx + w > EW - 10) { cx = 80; cy += 12; }   // wrap onto a second row
        txt(cats[c], cx + w / 2, cy, 7, cats[c] === category ? C.green : C.dim, true, 1);
        hit("cat", cx, cy - 9, w, 12, cats[c]);
        cx += w + 2;
    }
    y = cy;
    var list = destinations(p, p.selected, query).filter(function (d) { return category === "All" || d.category === category; });
    scroll = clamp(scroll, 0, Math.max(0, list.length - LIST_ROWS));
    var ly = y + 6;
    rect(10, ly, EW - 20, LIST_ROWS * 17 + 4, C.recess, 2);
    hit("list", 10, ly, EW - 20, LIST_ROWS * 17 + 4, list.length);   // under the rows: the wheel scrolls, clicks pick rows
    for (var r = 0; r < LIST_ROWS && scroll + r < list.length; r++) {
        var d = list[scroll + r], ry = ly + 2 + r * 17, sel = d.id === slot.dest, prm = PARAMS[d.id];
        if (sel) rect(12, ry, EW - 24, 16, C.greenDim, 2);
        txt(fit(d.label, 10, 220), 18, ry + 12, 10, sel ? C.green : C.white, false, 0);
        txt(d.category, 270, ry + 12, 8, C.dim, false, 0);
        txt(encodingLabel(prm), EW - 16, ry + 12, 8, C.dim, false, 2);
        hit("dest", 12, ry, EW - 24, 16, { path: base + "dest", value: d.id });
    }
    txt(list.length + " match" + (list.length === 1 ? "" : "es") + (list.length > LIST_ROWS ? " · scroll" : ""), EW - 10, y + 22 + LIST_ROWS * 17 + 2, 7, C.faint, false, 2);
    return y + 22 + LIST_ROWS * 17 + 12;   // where the next row starts
}

function encodingLabel(prm) {
    if (prm.encoding.type === "band") return "CC " + prm.encoding.cc + " · " + prm.labels.length + " options";
    var e = prm.encoding, scope = { track: "trk", fx: "FX", perf: "PERF" }[prm.scope];
    return (e.type === "cc14" ? "CC " + e.cc + "/" + e.ccLsb : "CC " + e.cc) + " · NRPN " + e.nrpn[0] + ":" + e.nrpn[1] + " · " + scope;
}

// ---------------------------------------------------------------- SETUP page

/** D-Thing SETUP: no channels or machines to set; what the unit needs for BOP's messages to act. */
function drawSetupDthing(p) {
    var y = PAGE_Y;
    heading("OUTPUT  (D-Thing device, BOP mode)", y);
    var lines = ["Sent through the D-Thing device on its own MIDI channel (its SETUP page), so the",
        "unit hears exactly what the track sends. The D-Thing never answers: nothing here confirms",
        "that the unit acted.", "",
        "On the unit:  MIDI Mode menu item selected = the step notes play steps (any Clock switch).",
        "Clock switch on MIDI = Length / Pattern / Clock Mult (CC16-18) act; otherwise ignored.", "",
        "This edits the live remapping inside Max only. The BopPad's own preset (what each",
        "quadrant sends) is set in the BopPad Editor; AVO BOP never writes the pad."];
    for (var l = 0; l < lines.length; l++) txt(lines[l], 10, y + 22 + l * 13, 8, C.label, false, 0);
    y += 22 + lines.length * 13 + 10;
    heading("STEP NOTES  (fixed by the unit: any octave)", y);
    var names = ["C", "D", "E", "F", "G", "A", "B♭", "B"];
    for (var s = 0; s < names.length; s++) txt((s + 1) + " = " + names[s], 10 + s * 52, y + 20, 9, C.white, true, 0);
}

function drawSetup(p, qd) {
    if (p.target === "dthing") return drawSetupDthing(p);
    var inst = p.instruments[qd.instrument];
    var gl = p.global, y = PAGE_Y;
    heading("OUTPUT", y);
    segment(10, y + 10, 200, ["DIRECT", "SPLIT"], gl.outputMode === "split" ? 1 : 0, "global.outputMode", ["direct", "split"]);
    var lines = gl.outputMode === "split"
        ? ["One AVO BOP Out device per Rytm channel in use, each on its own MIDI track (MIDI To = Rytm on",
            "that channel). This track's MIDI To: No Output. Out helpers seen: " + (view.helpers.length ? view.helpers.join(", ") : "none")]
        : ["This track's MIDI To = Rytm, channel = AUTO (" + gl.autoChannel + "). Live sends one channel per track, so",
            "triggers work and CCs reach the Rytm's ACTIVE track. Now: " + (view.midiTo || "?") + (view.midiToCh ? " · " + view.midiToCh : "")];
    for (var l = 0; l < lines.length; l++) txt(lines[l], 10, y + 40 + l * 11, 8, C.label, false, 0);
    y += 78;
    heading("RYTM MIDI CHANNELS  (MIDI CONFIG > CHANNELS on the Rytm; 0 = OFF)", y);
    number("AUTO", 10, y + 14, 60, gl.autoChannel, "global.autoChannel", 1, 16, 1);
    number("FX", 76, y + 14, 60, gl.fxChannel, "global.fxChannel", 0, 16, 1, chName);
    number("PERF", 142, y + 14, 60, gl.perfChannel, "global.perfChannel", 0, 16, 1, chName);
    for (var t = 0; t < 12; t++) {
        var col = t % 6, row = Math.floor(t / 6);
        number(INSTRUMENTS[t], 10 + col * 70, y + 50 + row * 34, 62, gl.trackChannels[t], "global.trackChannels." + t, 0, 16, 1, chName);
    }
    y += 130;
    heading("TRIGGER ROUTE", y);
    txt("NORMAL", 10, y + 22, 8, C.label, true, 0);
    segment(70, y + 11, 150, ["AUTO CH", "TRACK CH"], gl.normalTriggerChannel === "track" ? 1 : 0, "global.normalTriggerChannel", ["auto", "track"]);
    txt("CHROMATIC", 230, y + 22, 8, C.label, true, 0);
    segment(290, y + 11, 140, ["AUTO CH", "TRACK CH"], gl.chromaticChannel === "track" ? 1 : 0, "global.chromaticChannel", ["auto", "track"]);
    txt("Manual 8.6: notes 0–11 trigger tracks 1–12; 12–59 play the active track. Track-channel routes are unverified.", 10, y + 42, 8, C.dim, false, 0);
    y += 58;
    heading("MACHINE ON THE " + inst.id + " TRACK (PAD " + qd.id + ")  (names the SYNTH slots; AVO BOP cannot read it from the Rytm)", y);
    var machines = [""].concat(DB.trackMachines[inst.id]), mi = machines.indexOf(inst.machine);
    button("‹", 10, y + 12, 24, "set", { path: "instruments." + qd.instrument + ".machine", value: machines[(mi + machines.length - 1) % machines.length] });
    rect(38, y + 12, 200, 20, C.recess, 2);
    txt(inst.machine || "any (generic Synth 1–8)", 138, y + 26, 10, C.white, true, 1);
    button("›", 242, y + 12, 24, "set", { path: "instruments." + qd.instrument + ".machine", value: machines[(mi + 1) % machines.length] });
}

// ---------------------------------------------------------------- INPUT page

function drawInput(p) {
    var inp = p.global.input, y = PAGE_Y;
    heading("BOPPAD QUADRANTS  (the channel each one sends on; NOTE tells quadrants on one channel apart)", y);
    for (var q = 0; q < 4; q++) {
        var qd = p.quadrants[q], qx = 10 + q * 106;
        button(qd.id + " · " + p.instruments[qd.instrument].id, qx, y + 10, 100, "set", { path: "selected", value: q }, q === p.selected);
        number("IN CH", qx, y + 42, 48, qd.channel, "quadrants." + q + ".channel", 1, 16, 1);
        number("NOTE", qx + 52, y + 42, 48, qd.note, "quadrants." + q + ".note", -1, 127, 1, function (v) { return v < 0 ? "any" : v; });
        // the Rytm assigns instruments on the device panel; the D-Thing has no AVO BOP panel, so its step is set here
        if (p.target === "dthing") number("PLAYS STEP", qx, y + 76, 100, qd.instrument, "quadrants." + q + ".instrument", 0,
            p.instruments.length - 1, 1, function (v) { return v + 1; });
    }
    y += p.target === "dthing" ? 110 : 76;
    heading("WHAT THE BOPPAD PRESET SENDS FOR EACH SOURCE  (velocity = the note's velocity)", y);
    for (var i = 0; i < INPUT_NAMES.length; i++) {
        var name = INPUT_NAMES[i], spec = inp[name], ry = y + 14 + i * 34;
        txt(SOURCE_LABELS[name].toUpperCase(), 10, ry + 12, 9, C.white, true, 0);
        var labels = INPUT_TYPE_LIST.map(function (t) { return INPUT_TYPE_SHORT[t]; });
        segment(100, ry, 230, labels, INPUT_TYPE_LIST.indexOf(spec.type), "global.input." + name,
            INPUT_TYPE_LIST.map(function (t) { return t === "cc" ? { type: "cc", cc: spec.cc === undefined ? 20 + i : spec.cc } : { type: t }; }));
        if (spec.type === "cc") number("CC", 340, ry - 6, 60, spec.cc, "global.input." + name + ".cc", 0, 127, 1);
    }
    y += 14 + 4 * 34 + 6;
    toggle("Unassigned channel pressure = Pressure", 10, y, inp.acceptChannelPressure, "global.input.acceptChannelPressure");
    toggle("Unassigned poly aftertouch = Pressure", 10, y + 20, inp.acceptPolyPressure, "global.input.acceptPolyPressure");
    y += 50;
    heading("NOTES", y);
    var notes = ["The BopPad sends what its own preset says (BopPad Editor). docs/BOPPAD_SETUP.md lists",
        "the modlines that match this profile. AVO BOP never writes the BopPad.",
        "Program / bank changes, clock and transport from the BopPad are dropped."];
    for (var n = 0; n < notes.length; n++) txt(notes[n], 10, y + 18 + n * 12, 8, C.label, false, 0);
}

// ---------------------------------------------------------------- PRESET page

function drawPreset(p) {
    txt("NAME", TEXT_X, TEXT_Y - 2, 7, C.dim, true, 0);
    rect(TEXT_X, TEXT_Y, TEXT_W, TEXT_H, C.recess, 2);
    button("RENAME TO TEXT", 230, TEXT_Y, 120, "rename", 0);
    var y = PAGE_Y + 4;
    heading("PRESET  " + p.name + "  ·  format " + p.format + " v" + p.version, y);
    button("IMPORT…", 10, y + 12, 100, "do", "@import");
    button("EXPORT…", 116, y + 12, 100, "do", "@export");
    button("RESET TO DEFAULT", 222, y + 12, 140, "do", "@reset");
    var notes = p.target === "dthing"
        ? ["Saved with the Live set (the D-Thing device's BOP map) and kept while the device",
            "is in EXTERNAL, MIDI or INTERNAL. Every change acts at once: there is no Send step.",
            "Exported .avobop.json files use the shared AVO BOP format (target: dthing);",
            "Rytm presets can't be imported here, and D-Thing presets can't go into AVO BOP."]
        : ["Saved with the Live set automatically, and continuously to",
            "~/Documents/AVO BOP/last-session.avobop.json.",
            "Exported .avobop.json files are the shared format for AVO BOP.app (docs/MAPPING.md).",
            "Trigger mode, chromatic note, instrument and the MOD macros are Live parameters:",
            "importing a preset sets them (and records automation when Live is recording)."];
    for (var n = 0; n < notes.length; n++) txt(notes[n], 10, y + 52 + n * 12, 8, C.label, false, 0);
}

// ---------------------------------------------------------------- MONITOR page

function drawMonitor() {
    var y = PAGE_Y;
    var dthing = view.preset.target === "dthing";
    heading("LAST MIDI  (IN = from the BopPad or a clip, OUT = to the " + targetOf(view.preset).label + ")", y);
    rect(10, y + 8, EW - 20, 12 * 14 + 8, C.recess, 2);
    for (var i = 0; i < view.monitor.length; i++) {
        var line = view.monitor[i];
        txt(line, 18, y + 24 + i * 14, 9, line.indexOf("OUT") === 0 ? C.green : C.label, false, 0);
    }
    y += 12 * 14 + 30;
    txt("MIDI To: " + (view.midiTo || "?") + (view.midiToCh ? " · " + view.midiToCh : ""), 10, y, 9, C.label, true, 0);
    if (!dthing) txt("AVO BOP Out helpers: " + (view.helpers.length ? "ch " + view.helpers.join(", ") : "none"), 10, y + 16, 9, C.label, true, 0);
    button("REFRESH", 10, y + 28, 90, "refresh", 0);
}

// ================================================================== mouse

function findHit(x, y) {
    for (var i = hits.length - 1; i >= 0; i--) {
        var h = hits[i];
        if (x >= h.x && x < h.x + h.w && y >= h.y && y < h.y + h.h) return h;
    }
    return null;
}

function onclick(x, y, button, cmd, shift) {
    var h = findHit(x, y);
    drag = null;
    if (!h) return;
    if (h.id === "page") curPage = h.arg;
    else if (h.id === "slot") send("@slot", h.arg);
    else if (h.id === "set" || h.id === "dest") send(h.arg.path, h.arg.value);
    else if (h.id === "cat") { category = h.arg; scroll = 0; }
    else if (h.id === "num") drag = { y: y, start: h.arg.value, arg: h.arg, fine: shift };
    else if (h.id === "do") send(h.arg, 0);
    else if (h.id === "rename") { if (query) send("name", query); }
    else if (h.id === "refresh") outlet(0, "editorready");
    mgraphics.redraw();
}

function numberValue(arg, value) {
    var v = clamp(value, arg.lo, arg.hi);
    return arg.step >= 1 ? Math.round(v) : Math.round(v / arg.step) * arg.step;
}

function ondrag(x, y, button, cmd, shift) {
    if (!drag || !button) { drag = null; return; }
    var steps = Math.round((drag.y - y) / DRAG_PX), a = drag.arg;
    var v = numberValue(a, drag.start + steps * a.step * (drag.fine ? 0.2 : 1));
    if (v !== a.value) { a.value = v; send(a.path, Number(v.toFixed(4))); }
}

function onwheel(x, y, wheelX, wheelY, cmd, shift) {
    var h = findHit(x, y);
    if (!h || wheelY === 0) return;
    var dir = wheelY > 0 ? 1 : -1;
    if (h.id === "list" || h.id === "dest") { scroll = Math.max(0, scroll - dir); mgraphics.redraw(); }
    else if (h.id === "num") send(h.arg.path, Number(numberValue(h.arg, h.arg.value + dir * h.arg.step * (shift ? 0.2 : 1)).toFixed(4)));
}
