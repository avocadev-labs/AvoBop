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
var PAGES = ["slot", "setup", "input", "boppad", "preset", "monitor"];
var PAGE_LABELS = ["MOD", "SETUP", "INPUT", "BOPPAD", "PRESET", "MONITOR"];
var SOURCE_SHORT = ["OFF", "VEL", "PRES", "RAD", "INIT", "REL"];
var INPUT_TYPE_SHORT = { cc: "CC", chanpressure: "CH PR", polypressure: "POLY", pitchbend: "PB", none: "NONE" };
var INPUT_TYPE_LIST = ["cc", "chanpressure", "polypressure", "pitchbend", "none"];
var INPUT_NAMES = ["pressure", "radius", "initialRadius", "relativeRadius"];

var C = {    // the BopPad Editor's palette (boppad.js); accent = the quadrant being edited, set by setAccent()
    bg: PAD_GREYS.window, recess: [0.215, 0.215, 0.215, 1], edge: PAD_GREYS.border, panel: PAD_GREYS.panel,
    cell: PAD_GREYS.cell, white: [1, 1, 1, 1], label: [0.86, 0.86, 0.86, 1], dim: [0.60, 0.60, 0.60, 1],
    faint: [0.40, 0.40, 0.40, 1], accent: PAD_QUAD_COLORS[1], accentDim: padAccent(1).dim,
    amber: [0.996, 0.824, 0.196, 1], key: PAD_GREYS.window
};

function setAccent(q) { var a = padAccent(q); C.accent = a.accent; C.accentDim = a.dim; }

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
    g.select_font_face(bold ? PAD_FONT.bold : PAD_FONT.regular);
    g.set_font_size(size);
    var w = g.text_measure(String(s))[0];
    color(c);
    g.move_to(align === 1 ? x - w / 2 : (align === 2 ? x - w : x), y);
    g.show_text(String(s));
    return w;
}

function fit(s, size, maxW) {
    g.select_font_face(PAD_FONT.regular);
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
        if (i === sel) { rect(x + i * cw + 1, y + 1, cw - 2, h - 2, C.accent, 1); frameRect(x + i * cw + 1, y + 1, cw - 2, h - 2, C.white, 1); }
        txt(labels[i], x + i * cw + cw / 2, y + 11, 8, i === sel ? C.white : C.dim, true, 1);
        hit("set", x + i * cw, y, cw, h, { path: path, value: values[i] });
    }
}

/** A number box: drag vertically or use the wheel; shift = fine. fmt turns the value into its label. */
function number(label, x, y, w, value, path, lo, hi, step, fmt) {
    txt(label, x, y, 7, C.dim, true, 0);
    rect(x, y + 3, w, 17, C.cell, 1);
    frameRect(x, y + 3, w, 17, C.accent, 1);
    txt(fmt ? fmt(value) : value, x + w / 2, y + 15, 10, C.white, true, 1);
    hit("num", x, y + 3, w, 17, { path: path, value: value, lo: lo, hi: hi, step: step });
}

function toggle(label, x, y, on, path) {
    rect(x, y, 14, 14, on ? C.accent : C.recess, 1);
    frameRect(x, y, 14, 14, on ? C.white : C.label, 1);
    if (on) rect(x + 4, y + 4, 6, 6, C.white, 1);
    txt(label, x + 20, y + 11, 9, on ? C.white : C.label, true, 0);
    hit("set", x, y, 20 + 8 * label.length, 14, { path: path, value: !on });
}

function button(label, x, y, w, id, arg, lit, h) {
    h = h || 20;
    rect(x, y, w, h, lit ? C.accent : C.key, 1);
    frameRect(x, y, w, h, lit ? C.white : C.label, 1);
    txt(label, x + w / 2, y + h / 2 + 3.5, h < 18 ? 8 : 9, C.white, lit, 1);
    hit(id, x, y, w, h, arg);
}

function lightTitle(s, x, y, size) {
    g.select_font_face(PAD_FONT.light);
    g.set_font_size(size);
    color(C.white);
    g.move_to(x, y);
    g.show_text(String(s));
}

/** Click (or wheel; shift-click = back) steps through values; labels[i] shows values[i]. send = {path} or {pad, what, q, n}. */
function cycle(x, y, w, h, labels, values, current, send) {
    var i = Math.max(0, values.indexOf(current));
    rect(x, y, w, h, C.cell, 1);
    frameRect(x, y, w, h, C.accent, 1);
    txt(fit(labels[i], 8, w - 4), x + w / 2, y + h / 2 + 3, 8, C.white, false, 1);
    hit("cycle", x, y, w, h, { values: values, index: i, send: send });
}

/** A pad number box without a label (drag / wheel), sending "@pad.set". */
function padNum(x, y, w, h, value, what, q, n, lo, hi, fmt) {
    rect(x, y, w, h, C.cell, 1);
    frameRect(x, y, w, h, C.accent, 1);
    txt(fmt ? fmt(value) : value, x + w / 2, y + h / 2 + 3, 8, value < 0 ? C.dim : C.white, false, 1);
    hit("num", x, y, w, h, { path: "@pad.set", pad: { what: what, q: q, n: n }, value: value, lo: lo, hi: hi, step: 1 });
}

/** Sends a number box's new value: preset paths take it as is, pad controls wrap it. */
function emit(arg, v) {
    if (arg.pad) send(arg.path, { what: arg.pad.what, q: arg.pad.q, n: arg.pad.n, value: v });
    else send(arg.path, v);
}

function chName(ch) { return ch === 0 ? "OFF" : String(ch); }
function heading(s, y) { txt(s, 10, y, 8, C.dim, true, 0); rect(10, y + 4, EW - 20, 1, C.edge); }

// ================================================================== paint

function paint() {
    hits = [];
    rect(0, 0, EW, EH, C.bg);
    var p = view.preset, qd = p.quadrants[p.selected], sx = p.target === SYNTRX, inst = sx ? null : p.instruments[qd.instrument];
    setAccent(curPage === "boppad" && view.pad ? view.pad.quad : p.selected);
    lightTitle(p.target === "dthing" || sx ? "AVO BOP · " + deviceLabel(p) : "AVO BOP", 10, 19, 16);
    txt("PAD " + qd.id + " › " + quadName(p, p.selected) + (inst && inst.machine ? " · " + inst.machine : "") + "  —  " + p.name,
        EW - 10, 18, 9, C.label, true, 2);
    var tw = (EW - 20) / PAGES.length;
    for (var i = 0; i < PAGES.length; i++) button(PAGE_LABELS[i], 10 + i * tw, 26, tw - 4, "page", PAGES[i], curPage === PAGES[i]);
    if (curPage !== "slot" && curPage !== "preset" && curPage !== "boppad") txt("search / name field (MOD, BOPPAD and PRESET pages)", TEXT_X + TEXT_W + 10, TEXT_Y + 14, 8, C.faint, false, 0);
    if (curPage === "slot") { if (sx) drawXYSlot(p, qd); else drawSlot(p, qd); }
    else if (curPage === "setup") { if (sx) drawSetupSyntrx(p); else drawSetup(p, qd); }
    else if (curPage === "input") drawInput(p);
    else if (curPage === "boppad") drawBoppad();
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
    txt(fit(slotSummary(p, p.selected, s), 10, 210), 100, y + 11, 10, slot.enabled ? C.accent : C.dim, true, 0);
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
        txt(cats[c], cx + w / 2, cy, 7, cats[c] === category ? C.accent : C.dim, true, 1);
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
        if (sel) rect(12, ry, EW - 24, 16, C.accentDim, 2);
        txt(fit(d.label, 10, 220), 18, ry + 12, 10, sel ? C.accent : C.white, false, 0);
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
        "quadrant sends) is on the BOPPAD page (needs AVO BOP Link) or in the BopPad Editor."];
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
        button(qd.id + " · " + quadName(p, q), qx, y + 10, 100, "set", { path: "selected", value: q }, q === p.selected);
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
    var notes = ["The BopPad sends what its own preset says. With AVO BOP Link running, BOPPAD > FOLLOW PAD",
        "fills this page from the pad, and MATCH PAD TO AVO writes this profile into the pad.",
        "Program / bank changes, clock and transport from the BopPad are dropped."];
    for (var n = 0; n < notes.length; n++) txt(notes[n], 10, y + 18 + n * 12, 8, C.label, false, 0);
}

// ---------------------------------------------------------------- BOPPAD page
// The BopPad Editor's window in the same order: presets / destination, the four note columns, the quadrant voice
// settings, the modline table, device settings. Every control edits the pad's edit buffer (live over AVO BOP Link).

var PAD_TYPE_IDS = ["off", "cc", "chanpressure", "polypressure", "pitchbend"];
var PAD_TYPE_LABELS = ["Off", "CC", "Ch Pressure", "Poly AT", "Pitch Bend"];
var PAD_GROUP_IDLE = [0.92, 0.92, 0.925, 1];   // the editor's idle note group
var MOD_COLS = [["", 14], ["MESSAGE", 58], ["CC", 28], ["SOURCE", 64], ["INV", 24], ["GAIN", 36], ["OFFSET", 32],
    ["CURVE", 54], ["MIN", 30], ["MAX", 30]];

function offFmt(v) { return v < 0 ? "off" : String(v); }
function gainFmt(v) { return (v / 100).toFixed(2); }
function padNoteFmt(v) { return v < 0 ? "off" : noteName(v) + " · " + v; }
function padAct(cmd, value) { return { cmd: cmd, value: value }; }
function padSet(what, q, n, value) { return padAct("set", { what: what, q: q, n: n, value: value }); }

function drawBoppad() {
    var pv = view.pad;
    if (!pv) { txt("Waiting for the device…", 10, PAGE_Y + 14, 9, C.dim, false, 0); return; }
    button("NAME", TEXT_X + TEXT_W + 6, TEXT_Y, 46, "padname", 0, false);
    txt(fit(padName(pv.fields) || "(no name)", 9, 150), TEXT_X + TEXT_W + 58, TEXT_Y + 14, 9, C.label, false, 0);
    txt(pv.link ? "LINK · " + (pv.port || "BopPad") : "NO LINK", EW - 10, TEXT_Y + 14, 8, pv.link ? C.label : C.amber, true, 2);
    drawPadPresets(pv);
    drawPadQuadrants(pv);
    drawPadVoice(pv);
    drawPadModlines(pv);
    drawPadDevice(pv);
}

function drawPadPresets(pv) {
    var y = PAGE_Y, x0 = 78, w = (EW - 26 - x0) / 4;
    rect(10, y, EW - 20, 44, C.panel, 1);
    txt("LOAD", 16, y + 15, 8, C.white, true, 0);
    txt("DESTINATION", 16, y + 35, 7, C.white, true, 0);
    for (var i = 0; i < 4; i++) {
        var name = pv.slots[i];
        button(fit((i + 1) + "  " + (name === null ? "—" : name), 8, w - 8), x0 + i * w, y + 4, w - 3, "pad", padAct("load", i + 1), false, 16);
        button(String(i + 1), x0 + i * 25, y + 24, 22, "pad", padAct("dest", i + 1), pv.dest === i + 1, 16);
    }
    button("SEND TO BOPPAD", x0 + 104, y + 24, 112, "pad", padAct("store", 0), false, 16);
    button(pv.reading ? "READING…" : "READ", x0 + 222, y + 24, 60, "pad", padAct("read", 0), pv.reading, 16);
    if (pv.edited) txt("edited", EW - 16, y + 36, 8, C.amber, true, 2);
}

function drawPadQuadrants(pv) {
    var f = pv.fields, y = PAGE_Y + 54, unison = f[PAD_UNISON];
    lightTitle("Quadrants", 10, y + 10, 13);
    txt(pv.fromPad ? "the pad's edit buffer" : "not read from the pad yet", 278, y + 9, 8, C.dim, false, 0);
    for (var q = 0; q < 4; q++) {
        var x = 10 + q * 66, sel = q === pv.quad, top = y + 26;
        txt(QUADRANTS[q], x + 30, y + 23, 11, sel ? C.white : C.label, false, 1);
        rect(x, top, 60, 92, sel ? PAD_QUAD_COLORS[q] : PAD_GROUP_IDLE, 2);
        hit("pad", x, y + 12, 60, 106, padAct("quad", q));
        for (var n = 0; n < PAD_NOTES; n++) padNum(x + 4, top + 4 + n * 14.5, 52, 12, f[padNoteField(q, n)], "note", q, n, -1, 127, padNoteFmt);
        if (unison >= 0 && unison !== q) {
            rect(x, top, 60, 92, [C.bg[0], C.bg[1], C.bg[2], 0.85], 2);
            txt("UNISON", x + 30, top + 48, 8, C.label, true, 1);
            hit("pad", x, top, 60, 92, padAct("quad", q));
        }
    }
}

function setting(label, x, y) { txt(label, x, y + 7, 7, C.label, false, 0); }

function drawPadVoice(pv) {
    var f = pv.fields, q = pv.quad, x = 278, y = PAGE_Y + 70, w = 70, c2 = x + w + 8;
    setting("MIDI Channel", x, y);
    padNum(x, y + 9, w, 13, f[padQuadField(q, "channel")] + 1, "channel", q, 0, 1, 16);
    setting("Bank Select", c2, y);
    padNum(c2, y + 9, w, 13, f[padQuadField(q, "bank")], "bank", q, 0, -1, 127, offFmt);
    setting("Program Change", x, y + 25);
    padNum(x, y + 34, w, 13, f[padQuadField(q, "program")], "program", q, 0, -1, 127, offFmt);
    setting("Strike Density", c2, y + 25);
    var ids = [], labels = [];
    for (var i = 0; i < PAD_DENSITY.length; i++) { ids.push(PAD_DENSITY[i].id); labels.push(PAD_DENSITY[i].label); }
    cycle(c2, y + 34, w, 13, labels, ids, f[padQuadField(q, "density")], { pad: true, what: "density", q: q, n: 0 });
    setting("Sensitivity", x, y + 50);
    padNum(x, y + 59, w, 13, padSensitivity(f, q), "sensitivity", q, 0, 1, 10);
    setting("Gain", c2, y + 50);
    padNum(c2, y + 59, w, 13, f[padQuadField(q, "gain")], "gain", q, 0, 25, 175, gainFmt);
    setting("Full Volume Change", x, y + 75);
    var fv = f[padQuadField(q, "fullVolume")] !== -1, vo = f[padQuadField(q, "velocityOverride")] !== -1;
    button(fv ? "ENABLED" : "DISABLED", x, y + 84, w, "pad", padSet("fullVolume", q, 0, !fv), fv, 13);
    setting("Velocity Override", c2, y + 75);
    button(vo ? "ENABLED" : "DISABLED", c2, y + 84, w, "pad", padSet("velocityOverride", q, 0, !vo), vo, 13);
    rect(EW - 12, y, 2, 98, C.accent);
}

function drawPadModlines(pv) {
    var f = pv.fields, q = pv.quad, y = PAGE_Y + 182, x = 10, cols = [];
    for (var c = 0; c < MOD_COLS.length; c++) {
        cols.push(x);
        txt(MOD_COLS[c][0], x + MOD_COLS[c][1] / 2, y + 6, 7, C.label, false, 1);
        x += MOD_COLS[c][1] + 3;
    }
    for (var m = 0; m < PAD_MODLINES; m++) {
        var ry = y + 10 + m * 15, mt = padModType(f, q, m), src = padModSource(f, q, m);
        txt(m + 1, cols[0] + 7, ry + 10, 8, C.dim, true, 1);
        if (m === 0) { rect(cols[1], ry, MOD_COLS[1][1], 13, C.recess, 1); txt("Note", cols[1] + MOD_COLS[1][1] / 2, ry + 9.5, 8, C.white, false, 1); }
        else cycle(cols[1], ry, MOD_COLS[1][1], 13, PAD_TYPE_LABELS, PAD_TYPE_IDS, mt.type, { pad: true, what: "modType", q: q, n: m });
        if (mt.type === "cc") padNum(cols[2], ry, MOD_COLS[2][1], 13, mt.cc, "modCc", q, m, 0, 127);
        var srcLabels = [];
        for (var s = 0; s < SOURCES.length; s++) srcLabels.push(SOURCE_LABELS[SOURCES[s]]);
        cycle(cols[3], ry, MOD_COLS[3][1], 13, srcLabels, SOURCES, src.source, { pad: true, what: "modSource", q: q, n: m });
        if (src.source !== "off") button("INV", cols[4], ry, MOD_COLS[4][1], "pad", padSet("modInvert", q, m, !src.invert), src.invert, 13);
        padNum(cols[5], ry, MOD_COLS[5][1], 13, padModGain(f, q, m), "modGain", q, m, 10, 175, gainFmt);
        padNum(cols[6], ry, MOD_COLS[6][1], 13, f[padModField(q, m, "offset")], "modOffset", q, m, 0, 127);
        var curves = [];
        for (var k = 0; k < PAD_CURVES.length; k++) curves.push(k);
        cycle(cols[7], ry, MOD_COLS[7][1], 13, PAD_CURVES, curves, f[padModField(q, m, "curve")], { pad: true, what: "modCurve", q: q, n: m });
        padNum(cols[8], ry, MOD_COLS[8][1], 13, f[padModField(q, m, "min")], "modMin", q, m, 0, 127);
        padNum(cols[9], ry, MOD_COLS[9][1], 13, f[padModField(q, m, "max")], "modMax", q, m, 0, 127);
    }
    rect(EW - 12, y + 10, 2, 88, C.accent);
}

function drawPadDevice(pv) {
    var y = PAGE_Y + 288, unison = pv.fields[PAD_UNISON];
    for (var x = 10; x < EW - 10; x += 8) rect(x, y, 4, 1, C.label);
    lightTitle("Device Settings", 10, y + 16, 13);
    button(unison >= 0 ? "UNISON · " + QUADRANTS[unison] : "UNISON OFF", 10, y + 22, 96, "pad",
        padSet("unison", pv.quad, 0, unison >= 0 ? -1 : pv.quad), unison >= 0, 18);
    button("ALL QUADRANTS", 112, y + 22, 96, "pad", padAct("all", !pv.all), pv.all, 18);
    button("FOLLOW PAD", 214, y + 22, 100, "pad", padAct("follow", !pv.follow), pv.follow, 18);
    button("MATCH PAD TO AVO", 320, y + 22, 110, "pad", padAct("match", 0), false, 18);
    txt("FOLLOW PAD: AVO BOP's input page reads what the pad sends. MATCH: the pad sends what AVO BOP expects.",
        10, y + 52, 7, C.dim, false, 0);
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
    var shared = ["Each DEVICE tab keeps its own preset; all three are saved with the Live set and",
        "continuously to ~/Documents/AVO BOP/last-session.avobop.json. EXPORT writes this tab's preset;",
        "IMPORT puts a preset on the tab of its device and switches to it."];
    var notes = p.target === SYNTRX
        ? shared.concat(["SYNTRX presets (target: syntrx) are M4L-only for now: AVO BOP.app does not play them.",
            "The MOD 1-4 macros (On / Depth / Lo / Hi) are Live parameters and act on SYNTRX slots too."])
        : p.target === "dthing"
        ? shared.concat(["D-Thing presets use the shared format (target: dthing): what the pad plays is sent",
            "on this track's MIDI To (the D-Thing device's track)."])
        : shared.concat(["Exported .avobop.json files are the shared format for AVO BOP.app (docs/MAPPING.md).",
            "Trigger mode, chromatic note, instrument and the MOD macros are Live parameters:",
            "importing a preset sets them (and records automation when Live is recording)."]);
    for (var n = 0; n < notes.length; n++) txt(notes[n], 10, y + 52 + n * 12, 8, C.label, false, 0);
    if (p.target !== SYNTRX) return;
    y += 52 + notes.length * 12 + 12;
    heading("SYNTRX FACTORY PRESETS  (loading one replaces this tab's preset; RESET = 01)", y);
    for (var i = 0; i < SYNTRX_FACTORY_NAMES.length; i++) {
        var name = SYNTRX_FACTORY_NAMES[i];
        button(name, 10 + (i % 2) * 215, y + 12 + Math.floor(i / 2) * 26, 205, "set", { path: "@factory", value: i }, name === p.name);
    }
}

// ---------------------------------------------------------------- SYNTRX II pages

function msFmt(v) { return v + " ms"; }
function pctFmt(v) { return Math.round(v * 100) + "%"; }
var CURVE_LABELS = ["LINEAR", "EXP", "LOG", "S"];
var RETURN_LABELS = ["HOLD LAST", "CENTRE", "BASE", "TIMED"];

/** MOD page for a SYNTRX slot: source -> axis window, then envelope, slew and release processors. */
function drawXYSlot(p, qd) {
    var s = view.slot, slot = qd.mods[s], base = "quadrants." + p.selected + ".mods." + s + ".";
    for (var k = 0; k < SLOTS; k++) button("MOD " + (k + 1), 230 + k * 51, TEXT_Y, 48, "slot", k, k === s);
    var y = PAGE_Y;
    toggle("ENABLED", 10, y, slot.enabled, base + "enabled");
    txt(fit(xySlotSummary(p, p.selected, s), 10, 210), 100, y + 11, 10, slot.enabled ? C.accent : C.dim, true, 0);
    for (var q = 0; q < 4; q++) button(QUADRANTS[q], 330 + q * 26, y - 3, 24, "set", { path: "selected", value: q }, q === p.selected);
    y += 24;
    txt("SOURCE", 10, y, 7, C.dim, true, 0);
    segment(10, y + 4, EW - 20, SOURCE_SHORT, SOURCES.indexOf(slot.source), base + "source", SOURCES);
    y += 30;
    txt("AXIS", 10, y, 7, C.dim, true, 0);
    segment(10, y + 4, 160, ["X", "Y", "X+Y"], XY_AXES.indexOf(slot.axis), base + "axis", XY_AXES);
    number("FROM", 186, y, 60, slot.min, base + "min", 0, 127, 1);
    number("TO", 252, y, 60, slot.max, base + "max", 0, 127, 1);
    number("RANDOM", 318, y, 60, slot.random, base + "random", 0, 1, 0.05, pctFmt);
    y += 32;
    txt("CURVE", 10, y, 7, C.dim, true, 0);
    segment(10, y + 4, 200, CURVE_LABELS, CURVES.indexOf(slot.curve), base + "curve", CURVES);
    toggle("INVERT", 226, y + 5, slot.invert, base + "invert");
    txt("64 = centre · TO < FROM = downward", 300, y + 15, 8, C.dim, false, 0);
    y += 30;
    heading("ENVELOPE  (started by the pad's hit; times × ENV TIME on SETUP)", y);
    toggle("ON", 10, y + 21, slot.env.on, base + "env.on");
    number("ATTACK", 60, y + 15, 60, slot.env.attack, base + "env.attack", 0, 10000, 5, msFmt);
    number("DECAY", 126, y + 15, 60, slot.env.decay, base + "env.decay", 0, 10000, 10, msFmt);
    number("AMOUNT", 192, y + 15, 56, slot.env.amount, base + "env.amount", 0, 1, 0.05, pctFmt);
    segment(256, y + 19, 174, ["RESTART", "LEGATO"], XY_RETRIGGERS.indexOf(slot.env.retrigger), base + "env.retrigger", XY_RETRIGGERS);
    y += 46;
    txt("DECAY CURVE", 10, y, 7, C.dim, true, 0);
    segment(10, y + 4, 200, CURVE_LABELS, CURVES.indexOf(slot.env.curve), base + "env.curve", CURVES);
    y += 34;
    heading("SLEW  (ms for a full 0–127 sweep; 0 = instant)", y);
    number("RISE", 10, y + 15, 60, slot.slew.rise, base + "slew.rise", 0, 10000, 5, msFmt);
    number("FALL", 76, y + 15, 60, slot.slew.fall, base + "slew.fall", 0, 10000, 5, msFmt);
    number("AMOUNT", 142, y + 15, 60, slot.slew.amount, base + "slew.amount", 0, 1, 0.05, pctFmt);
    y += 46;
    heading("ON RELEASE  (the pad's last note ends)", y);
    segment(10, y + 19, 260, RETURN_LABELS, XY_RETURNS.indexOf(slot.ret.mode), base + "ret.mode", XY_RETURNS);
    number("BASE", 280, y + 15, 60, slot.ret.base, base + "ret.base", 0, 127, 1);
    number("TIME", 346, y + 15, 70, slot.ret.time, base + "ret.time", 0, 10000, 10, msFmt);
    var why = { hold: "keeps its last value until the next hit or RESET", center: "slews back to the centre, then lets go",
        base: "slews to BASE and rests there", timed: "glides to BASE in TIME (BASE 64 = centre, then lets go)" };
    txt(why[slot.ret.mode], 10, y + 52, 8, C.label, false, 0);
}

/** SETUP page for the SYNTRX: where the joystick goes, how pads combine, the pads' notes, the suggested matrix. */
function drawSetupSyntrx(p) {
    var gl = p.global, y = PAGE_Y;
    heading("OUTPUT  (DIN MIDI in only: the SYNTRX never answers)", y);
    segment(10, y + 13, 120, ["DIRECT", "SPLIT"], gl.outputMode === "split" ? 1 : 0, "global.outputMode", ["direct", "split"]);
    number("CHANNEL", 140, y + 10, 56, gl.channel, "global.channel", 1, 16, 1);
    number("CC X", 202, y + 10, 56, gl.ccX, "global.ccX", 0, 119, 1);
    number("CC Y", 264, y + 10, 56, gl.ccY, "global.ccY", 0, 119, 1);
    number("CENTRE", 326, y + 10, 56, gl.center, "global.center", 0, 127, 1);
    var lines = gl.outputMode === "split"
        ? ["One AVO BOP Out per channel in use (MIDI To = the SYNTRX cable). Pads with OUT CH play there."]
        : ["MIDI To = the SYNTRX's USB-MIDI cable on CHANNEL: Live sends a track on one channel.",
            "CC X / CC Y must match the synth's MIDI settings (firmware default 70 / 71)."];
    for (var l = 0; l < lines.length; l++) txt(lines[l], 10, y + 44 + l * 11, 8, C.label, false, 0);
    y += 68;
    heading("JOYSTICK MIX  (several pads on one axis)", y);
    txt("X", 10, y + 24, 9, C.white, true, 0);
    segment(24, y + 13, 180, ["LAST", "MAX", "SUM", "AVG"], XY_POLICIES.indexOf(gl.policyX), "global.policyX", XY_POLICIES);
    txt("Y", 226, y + 24, 9, C.white, true, 0);
    segment(240, y + 13, 180, ["LAST", "MAX", "SUM", "AVG"], XY_POLICIES.indexOf(gl.policyY), "global.policyY", XY_POLICIES);
    txt("LAST = latest touch · MAX = largest deflection · SUM = deflections added, clipped · AVG = mean", 10, y + 42, 8, C.dim, false, 0);
    number("SMOOTH", 10, y + 52, 70, gl.smooth, "global.smooth", 0, 2000, 10, msFmt);
    number("ENV TIME", 86, y + 52, 70, gl.envScale, "global.envScale", 0.25, 4, 0.05, function (v) { return "×" + v.toFixed(2); });
    number("MAX RATE", 162, y + 52, 70, gl.rateMs, "global.rateMs", 2, 100, 1, function (v) { return "1 / " + v + " ms"; });
    y += 84;
    heading("PADS  (note, out channel, velocity / pressure response)", y);
    for (var q = 0; q < 4; q++) {
        var qd = p.quadrants[q], qx = 10 + q * 106, path = "quadrants." + q + ".";
        button(qd.id + " · " + quadName(p, q), qx, y + 10, 100, "set", { path: "selected", value: q }, q === p.selected);
        toggle("NOTE", qx, y + 36, qd.noteOn, path + "noteOn");
        number("NOTE #", qx, y + 60, 48, qd.outNote, path + "outNote", 0, 127, 1, noteName);
        number("OUT CH", qx + 52, y + 60, 48, qd.outChannel, path + "outChannel", 0, 16, 1, function (v) { return v === 0 ? "= " + gl.channel : v; });
        txt("VEL", qx, y + 98, 7, C.dim, true, 0);
        cycle(qx + 24, y + 89, 76, 13, CURVE_LABELS, CURVES, qd.velocityCurve, { path: path + "velocityCurve" });
        txt("PRES", qx, y + 115, 7, C.dim, true, 0);
        cycle(qx + 24, y + 106, 76, 13, CURVE_LABELS, CURVES, qd.pressureCurve, { path: path + "pressureCurve" });
    }
    y += 128;
    heading("MATRIX PINS TO SET ON THE SYNTRX  (MIDI cannot set pins)", y);
    var pins = p.matrix.length ? p.matrix : [{ source: "Joystick X", dest: "?", gain: 1 }];
    for (var i = 0; i < pins.length && i < 3; i++) {
        txt(pins[i].source + "  ›  " + pins[i].dest + "   gain " + pins[i].gain, 10, y + 18 + i * 12, 9, C.white, true, 0);
    }
    if (p.notes) txt(fit(p.notes, 8, EW - 20), 10, y + 20 + Math.min(pins.length, 3) * 12, 8, C.dim, false, 0);
}

// ---------------------------------------------------------------- MONITOR page

function drawMonitor() {
    var y = PAGE_Y;
    var dthing = view.preset.target === "dthing";
    heading("LAST MIDI  (IN = from the BopPad or a clip, OUT = to the " + deviceLabel(view.preset) + ")", y);
    rect(10, y + 8, EW - 20, 12 * 14 + 8, C.recess, 2);
    for (var i = 0; i < view.monitor.length; i++) {
        var line = view.monitor[i];
        txt(line, 18, y + 24 + i * 14, 9, line.indexOf("OUT") === 0 ? C.accent : C.label, false, 0);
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
    else if (h.id === "cycle") cycleTo(h.arg, shift ? -1 : 1);
    else if (h.id === "pad") send("@pad." + h.arg.cmd, h.arg.value);
    else if (h.id === "padname") send("@pad.set", { what: "name", q: 0, n: 0, value: query });
    else if (h.id === "do") send(h.arg, 0);
    else if (h.id === "rename") { if (query) send("name", query); }
    else if (h.id === "refresh") outlet(0, "editorready");
    mgraphics.redraw();
}

function cycleTo(arg, dir) {
    var n = arg.values.length, v = arg.values[(arg.index + dir + n) % n], s = arg.send;
    if (s.pad) send("@pad.set", { what: s.what, q: s.q, n: s.n, value: v });
    else send(s.path, v);
}

function numberValue(arg, value) {
    var v = clamp(value, arg.lo, arg.hi);
    return arg.step >= 1 ? Math.round(v) : Math.round(v / arg.step) * arg.step;
}

function ondrag(x, y, button, cmd, shift) {
    if (!drag || !button) { drag = null; return; }
    var steps = Math.round((drag.y - y) / DRAG_PX), a = drag.arg;
    var v = numberValue(a, drag.start + steps * a.step * (drag.fine ? 0.2 : 1));
    if (v !== a.value) { a.value = v; emit(a, Number(v.toFixed(4))); }
}

function onwheel(x, y, wheelX, wheelY, cmd, shift) {
    var h = findHit(x, y);
    if (!h || wheelY === 0) return;
    var dir = wheelY > 0 ? 1 : -1;
    if (h.id === "list" || h.id === "dest") { scroll = Math.max(0, scroll - dir); mgraphics.redraw(); }
    else if (h.id === "num") emit(h.arg, Number(numberValue(h.arg, h.arg.value + dir * h.arg.step * (shift ? 0.2 : 1)).toFixed(4)));
    else if (h.id === "cycle") cycleTo(h.arg, dir);
}
