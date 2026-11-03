// panel.js — the AVO BOP device face (jsui, mgraphics) and the owner of its state. build_device.py prepends core.js.
// Everything the BopPad sends arrives here byte by byte ("byte n" from [midiin]); core.js translates it and the result
// leaves through outlet 0 at once — there is no Send/Apply step. Outlet 0 messages (routed in build_device.py):
//   midi <bytes…>              -> load gate -> [midiout] (the track's MIDI To)
//   split <ch> <bytes…>        -> [s avobop.out] for the AVO BOP Out helper on that channel (SPLIT mode)
//   setparam <name> <value>    -> the hidden Live parameter <name> (it echoes back as "param <name> <value>")
//   editor <json>              -> the floating editor window;  openeditor -> opens it
//   opendialog / savedialog    -> file dialogs, answered by "import <path>" / "export <path>"
// Inputs: byte, param, edit, editorready, import, export, midito, midifrom, inports, hello, active, bang.
autowatch = 0;
inlets = 1;
outlets = 1;
mgraphics.init();
mgraphics.relative_coords = 0;
mgraphics.autofill = 0;

var VW = 760;
var VH = 169;
var FRAME_MS = 33;
var SMOOTH_TICK_MS = 10;
var LED_MS = 90;               // how long an activity LED stays lit after a message
var MESSAGE_MS = 2600;
var HELPER_TIMEOUT_MS = 3500;  // AVO BOP Out helpers say hello every second
var AUTOSAVE_MS = 1200;        // after the last change
var AUTOSAVE_NAME = "last-session.avobop.json";
var APP_DIR = "Documents/AVO BOP";      // shared with AVO BOP.app; install.sh creates it (Max js cannot)
var FILE_CHUNK = 16000;        // Max's File string calls are limited to 32767 characters
var GRID_X = 10, GRID_Y = 26, CELL_W = 56, CELL_H = 30, CELL_GAP = 4;
var MID_X = 258, MID_W = 140;
var MOD_X = 410, MOD_Y = 24, MOD_H = 22, MOD_STEP = 25, MOD_W = 340;
var FOOT_Y = 131;
var KEY_W = 26;                // note overlay: white key width

var C = {
    shellTop: [0.135, 0.137, 0.145, 1], shellBottom: [0.075, 0.077, 0.082, 1], edge: [0.24, 0.245, 0.26, 1],
    recess: [0.052, 0.054, 0.058, 1], key: [0.19, 0.195, 0.205, 1], keyHi: [0.235, 0.24, 0.25, 1],
    keyLo: [0.115, 0.118, 0.125, 1], white: [0.94, 0.94, 0.95, 1], label: [0.80, 0.81, 0.83, 1],
    dim: [0.48, 0.50, 0.53, 1], faint: [0.30, 0.31, 0.33, 1], green: [0.36, 0.92, 0.52, 1],
    greenDim: [0.11, 0.27, 0.16, 1], greenGlow: [0.36, 0.92, 0.52, 0.22], amber: [1.0, 0.70, 0.22, 1],
    red: [1.0, 0.33, 0.25, 1], ledOff: [0.17, 0.18, 0.19, 1], ivory: [0.86, 0.86, 0.84, 1], ebony: [0.10, 0.10, 0.11, 1]
};

var preset = defaultPreset();
var engine = createState(preset);
var parser = createParser();
var ui = {
    ready: false, active: true, overlay: null, editSlot: 0, octave: 3, inAt: -1e9, outAt: -1e9, rytmAt: -1e9,
    message: "", messageAt: -1e9, warn: false, meters: [0, 0, 0, 0], midiTo: null, midiToCh: null, midiFrom: null,
    inPorts: null, helpers: {}, unrouted: {}, dirty: true, changedAt: -1e9, saved: true, monitor: []
};
var hits = [];
var smoothTask = null;
var autosaveTask = null;

function now() { return new Date().getTime(); }

// ================================================================== lifecycle

function bang() {
    if (ui.ready) return;
    ui.ready = true;
    var frameTask = new Task(frame, this);
    frameTask.interval = FRAME_MS;
    frameTask.repeat();
    smoothTask = new Task(smoothStep, this);
    smoothTask.interval = SMOOTH_TICK_MS;
    autosaveTask = new Task(autosave, this);
    if (!ui.restored) restoreAutosave();
    pushAllParams();
    sendEditor();
}

function frame() {
    if (ui.dirty || now() - ui.inAt < 2 * LED_MS || now() - ui.outAt < 2 * LED_MS || now() - ui.messageAt < MESSAGE_MS + 100) {
        ui.dirty = false;
        mgraphics.redraw();
    }
}

function smoothStep() {
    var out = tick(engine, SMOOTH_TICK_MS);
    if (out.length) dispatch(out);
    if (isEmpty(engine.smooth)) smoothTask.cancel();
}

function isEmpty(obj) { for (var k in obj) if (obj.hasOwnProperty(k)) return false; return true; }

/** live.thisdevice outlet 1: device on/off. Turning off closes every sounding note. */
function active(on) {
    ui.active = !!on;
    if (!ui.active) dispatch(allNotesOff(engine));
    ui.dirty = true;
}

function notifydeleted() { dispatch(allNotesOff(engine)); }

// ================================================================== MIDI in -> core -> out

function byte(b) {
    var msg = parser.feed(b);
    if (!msg) return;
    ui.inAt = now();
    logMonitor("IN ", msg);
    if (!ui.active) return;
    var out = handleInput(engine, msg);
    if (out.length) dispatch(out);
    if (!isEmpty(engine.smooth) && smoothTask) smoothTask.repeat();
}

/** Sends core messages: DIRECT = the track's MIDI To (Live puts everything on its one channel); SPLIT = the helper
 *  for each Rytm channel, plus the track's own output for recording unless that output is the Rytm itself. */
function dispatch(out) {
    var split = preset.global.outputMode === "split", ownOut = !split || !midiToIsRytm();
    for (var i = 0; i < out.length; i++) {
        var m = out[i];
        if (ownOut) outlet(0, ["midi"].concat(m.bytes));
        if (split) {
            outlet(0, ["split", m.ch].concat(m.bytes));
            if (!helperAlive(m.ch)) ui.unrouted[m.ch] = now();
        }
        if (m.dest) meterFor(m);
        logMonitor("OUT", m.bytes);
    }
    if (out.length) { ui.outAt = now(); ui.dirty = true; }
}

function meterFor(m) {
    var inst = preset.instruments[preset.selected], p = PARAMS[m.dest];
    for (var s = 0; s < SLOTS; s++) {
        if (inst.mods[s].dest !== m.dest) continue;
        var top = p.encoding.type === "cc" ? p.range[1] : 16383;
        ui.meters[s] = top > 0 ? m.value / top : 0;
    }
}

function logMonitor(dir, bytes) {
    ui.monitor.push(dir + " " + bytes.join(" "));
    if (ui.monitor.length > 12) ui.monitor.shift();
}

function helperAlive(ch) { return now() - (ui.helpers[ch] || -1e9) < HELPER_TIMEOUT_MS; }

/** AVO BOP Out helpers announce their channel once a second. */
function hello(ch) {
    var fresh = !helperAlive(ch);
    ui.helpers[ch] = now();
    if (fresh) { delete ui.unrouted[ch]; ui.dirty = true; }
}

// ================================================================== Live parameters (automation, recall)

var INST_SHORT = INSTRUMENTS;

/** Pushes the preset's parameter-backed fields to the Live parameters (preset import / autosave restore). */
function pushAllParams() {
    outlet(0, "setparam", "inst", preset.selected);
    for (var i = 0; i < 12; i++) {
        outlet(0, "setparam", "trig" + i, preset.instruments[i].triggerMode === "chromatic" ? 1 : 0);
        outlet(0, "setparam", "note" + i, preset.instruments[i].chromaticNote);
    }
}

/** Echo of a Live parameter: "param <name> <value>". The parameters are the truth for these fields. */
function param(name, value) {
    var m, before = JSON.stringify([preset.selected, preset.instruments, engine.macros]);
    if (name === "inst") {
        selectInstrument(engine, clamp(Math.round(value), 0, 11));
    } else if ((m = /^trig(\d+)$/.exec(name))) {
        preset.instruments[+m[1]].triggerMode = value >= 0.5 ? "chromatic" : "normal";
    } else if ((m = /^note(\d+)$/.exec(name))) {
        preset.instruments[+m[1]].chromaticNote = clamp(Math.round(value), CHROMATIC_LO, CHROMATIC_HI);
    } else if ((m = /^mon(\d)$/.exec(name))) {
        engine.macros[+m[1]].on = value >= 0.5;
    } else if ((m = /^mdep(\d)$/.exec(name))) {
        engine.macros[+m[1]].depth = clamp(value / 100, 0, 1);
    } else if ((m = /^mlo(\d)$/.exec(name))) {
        engine.macros[+m[1]].lo = clamp(value / 100, 0, 1);
    } else if ((m = /^mhi(\d)$/.exec(name))) {
        engine.macros[+m[1]].hi = clamp(value / 100, 0, 1);
    } else return;
    // recall and our own setparam echo repeat known values: only a real change marks the set as edited
    if (JSON.stringify([preset.selected, preset.instruments, engine.macros]) !== before) changed(false);
}

// ================================================================== persistence

/** Live stores the whole preset with the set (hidden blob parameter). */
function getvalueof() { return JSON.stringify(preset); }

function setvalueof(text) {
    var raw;
    try { raw = JSON.parse(String(text)); } catch (e) { return; }
    if (adoptPreset(raw, false)) ui.restored = true;
}

/** Validates and installs a preset; held notes are closed. Returns true when it was accepted. */
function adoptPreset(raw, pushParams) {
    var res = validatePreset(raw);
    if (!res.ok) { say(res.errors[0], true); return false; }
    preset = res.preset;
    dispatch(loadPreset(engine, preset));
    if (res.errors.length) say("Loaded with " + res.errors.length + " fixed field(s): " + res.errors[0], true);
    if (pushParams && ui.ready) pushAllParams();
    changed(true);
    return true;
}

function changed(structural) {
    ui.dirty = true;
    ui.saved = false;
    ui.changedAt = now();
    notifyclients();
    if (autosaveTask) autosaveTask.schedule(AUTOSAVE_MS);
    if (structural) sendEditor();
    else sendEditorSoon();
}

var editorTimer = null;
function sendEditorSoon() {
    if (!editorTimer) editorTimer = new Task(sendEditor, this);
    editorTimer.schedule(60);
}

function homeDir() {
    // the device's own path gives the user folder ("Macintosh HD:/Users/<name>/…" or "/Users/<name>/…")
    var path = String(this.patcher && this.patcher.filepath ? this.patcher.filepath : "");
    var m = /(\/Users\/[^\/]+)\//.exec(path.replace(/^[^:\/]+:/, ""));
    return m ? m[1] : null;
}

function autosavePath() { var h = homeDir(); return h ? h + "/" + APP_DIR + "/" + AUTOSAVE_NAME : null; }

function writeText(path, text) {
    var f = new File(path, "write", "TEXT");
    if (!f.isopen) return false;
    for (var i = 0; i < text.length; i += FILE_CHUNK) f.writestring(text.substring(i, i + FILE_CHUNK));
    f.eof = f.position;
    f.close();
    return true;
}

function readText(path) {
    var f = new File(path, "read", "TEXT");
    if (!f.isopen) return null;
    var text = "";
    while (f.position < f.eof) text += f.readstring(Math.min(FILE_CHUNK, f.eof - f.position));
    f.close();
    return text;
}

function autosave() {
    var path = autosavePath();
    if (path && writeText(path, JSON.stringify(preset, null, 1))) ui.saved = true;
}

function restoreAutosave() {
    var path = autosavePath(), text = path ? readText(path) : null;
    if (!text) return;
    try { if (adoptPreset(JSON.parse(text), false)) say("Restored last session", false); } catch (e) { say("Last session file unreadable", true); }
}

/** "import <path>" from [opendialog]. */
function import_(path) {
    var text = readText(String(path));
    if (text === null) { say("Cannot read " + path, true); return; }
    try { if (adoptPreset(JSON.parse(text), true)) say("Imported " + preset.name, false); }
    catch (e) { say("Not JSON: " + path, true); }
}

/** "export <path>" from [savedialog]. */
function export_(path) {
    var p = String(path);
    if (!/\.json$/i.test(p)) p += ".avobop.json";
    say(writeText(p, JSON.stringify(preset, null, 1)) ? "Exported " + p.replace(/^.*\//, "") : "Cannot write " + p, false);
}

function anything() {
    var args = arrayfromargs(arguments);
    if (messagename === "import") import_(args.join(" "));
    else if (messagename === "export") export_(args.join(" "));
}

// ================================================================== editor window

function sendEditor() {
    outlet(0, "editor", JSON.stringify({ preset: preset, slot: ui.editSlot, monitor: ui.monitor,
        helpers: helperList(), midiTo: ui.midiTo, midiToCh: ui.midiToCh }));
}

function helperList() {
    var list = [];
    for (var ch = 1; ch <= 16; ch++) if (helperAlive(ch)) list.push(ch);
    return list;
}

function editorready() { sendEditor(); }

/** "edit <path> <json value>" from the editor: one validated change. */
function edit(path, jsonValue) {
    var value;
    // Max may hand a string value over without its JSON quotes: then the text itself is the value
    try { value = JSON.parse(String(jsonValue)); } catch (e) { value = String(jsonValue); }
    if (path === "@slot") { ui.editSlot = clamp(value, 0, SLOTS - 1); sendEditor(); return; }
    if (path === "@preset") { adoptPreset(value, true); return; }
    if (path === "@reset") { adoptPreset(defaultPreset(), true); say("Reset to default", false); return; }
    if (path === "@export") { outlet(0, "savedialog"); return; }
    if (path === "@import") { outlet(0, "opendialog"); return; }
    var res = applyEdit(preset, path, value);
    if (!res.ok) { say(res.errors[0] || "Edit refused", true); sendEditor(); return; }
    preset = res.preset;
    dispatch(loadPreset(engine, preset));
    if (/^instruments\.\d+\.(triggerMode|chromaticNote)$/.test(path) || path === "selected") pushAllParams();
    changed(true);
}

// ================================================================== routing status (avobop_route.js, [midiinfo])

function midito(name, chName) { ui.midiTo = String(name); ui.midiToCh = chName === undefined ? null : String(chName); ui.dirty = true; }
function midifrom(name) { ui.midiFrom = String(name); ui.dirty = true; }

function inports(cmd, name) {
    if (cmd === "clear") ui.scan = [];
    else if (cmd === "append" && ui.scan) ui.scan.push(String(name));
    else if (cmd === "done" && ui.scan) { ui.inPorts = ui.scan; ui.scan = null; ui.dirty = true; }
}

function midiToIsRytm() { return /rytm/i.test(ui.midiTo || ""); }

/** BopPad presence: its port in the system list (null = list unavailable) and the track's MIDI From. */
function bopStatus() {
    var port = null;
    if (ui.inPorts && ui.inPorts.length) {
        port = false;
        for (var i = 0; i < ui.inPorts.length; i++) if (/boppad/i.test(ui.inPorts[i])) port = true;
    }
    var from = ui.midiFrom === null ? null : (/boppad|all ins/i.test(ui.midiFrom));
    if (port === false) return { ok: false, text: "BopPad not connected" };
    if (from === false) return { ok: false, text: "MIDI From: " + ui.midiFrom + " (set BopPad)" };
    if (port && from) return { ok: true, text: "BopPad" };
    return { ok: null, text: "BopPad ?" };
}

/** What the output strip says, and whether it is a warning. */
function outStatus() {
    var g = preset.global;
    if (g.outputMode === "split") {
        var missing = [];
        for (var ch in ui.unrouted) if (ui.unrouted.hasOwnProperty(ch) && !helperAlive(+ch)) missing.push(ch);
        if (missing.length) return { warn: true, text: "SPLIT: no AVO BOP Out on ch " + missing.join(",") };
        if (midiToIsRytm()) return { warn: true, text: "SPLIT: this track's MIDI To muted (use Out helpers)" };
        return { warn: false, text: "SPLIT · Out ch " + (helperList().join(",") || "none yet") };
    }
    if (ui.midiTo === null) return { warn: false, text: "DIRECT · MIDI To ?" };
    if (!midiToIsRytm()) return { warn: true, text: "DIRECT · MIDI To: " + ui.midiTo + " (set Rytm)" };
    var chNum = ui.midiToCh ? parseInt(String(ui.midiToCh).replace(/\D+/g, ""), 10) : NaN;
    if (!isNaN(chNum) && chNum !== g.autoChannel) return { warn: true, text: "DIRECT · MIDI To ch " + chNum + " ≠ AUTO " + g.autoChannel };
    return { warn: false, text: "DIRECT · Rytm AUTO ch " + g.autoChannel + " (CCs: active track)" };
}

function say(text, warn) { ui.message = String(text); ui.warn = !!warn; ui.messageAt = now(); ui.dirty = true; }

// ================================================================== drawing helpers

var g = mgraphics;

function color(c) { g.set_source_rgba(c[0], c[1], c[2], c[3]); }

function rect(x, y, w, h, c, r) {
    color(c);
    if (r) g.rectangle_rounded(x, y, w, h, r, r); else g.rectangle(x, y, w, h);
    g.fill();
}

function strokeRect(x, y, w, h, c, r, lw) {
    color(c);
    g.set_line_width(lw || 1);
    if (r) g.rectangle_rounded(x + 0.5, y + 0.5, w - 1, h - 1, r, r); else g.rectangle(x + 0.5, y + 0.5, w - 1, h - 1);
    g.stroke();
}

function vgrad(x, y, w, h, top, bottom, r) {
    var p = g.pattern_create_linear(x, y, x, y + h);
    p.add_color_stop_rgba(0, top[0], top[1], top[2], top[3]);
    p.add_color_stop_rgba(1, bottom[0], bottom[1], bottom[2], bottom[3]);
    g.set_source(p);
    if (r) g.rectangle_rounded(x, y, w, h, r, r); else g.rectangle(x, y, w, h);
    g.fill();
}

/** align: 0 left, 1 centre, 2 right. Returns the text width. */
function text(s, x, y, size, c, bold, align) {
    g.select_font_face(bold ? "Arial Bold" : "Arial");
    g.set_font_size(size);
    var w = g.text_measure(String(s))[0];
    color(c);
    g.move_to(align === 1 ? x - w / 2 : (align === 2 ? x - w : x), y);
    g.show_text(String(s));
    return w;
}

/** Shortens s with an ellipsis until it fits maxW. */
function fit(s, size, bold, maxW) {
    g.select_font_face(bold ? "Arial Bold" : "Arial");
    g.set_font_size(size);
    var t = String(s);
    if (g.text_measure(t)[0] <= maxW) return t;
    while (t.length > 1 && g.text_measure(t + "…")[0] > maxW) t = t.substring(0, t.length - 1);
    return t + "…";
}

function led(x, y, on, c) {
    rect(x - 4, y - 4, 8, 8, on ? c : C.ledOff, 8);
    if (on) rect(x - 6, y - 6, 12, 12, [c[0], c[1], c[2], 0.20], 12);
}

function hit(id, x, y, w, h, arg) { hits.push({ id: id, x: x, y: y, w: w, h: h, arg: arg }); }

/** A hardware key: raised graphite cap, green when lit. */
function keycap(x, y, w, h, label, lit, size) {
    if (lit) {
        rect(x - 1, y - 1, w + 2, h + 2, C.greenGlow, 4);
        vgrad(x, y, w, h, [0.14, 0.34, 0.20, 1], [0.08, 0.22, 0.13, 1], 3);
        strokeRect(x, y, w, h, C.green, 3, 1);
    } else {
        vgrad(x, y, w, h, C.keyHi, C.keyLo, 3);
        strokeRect(x, y, w, h, C.edge, 3, 1);
        rect(x + 2, y + h - 2, w - 4, 1, [0, 0, 0, 0.35]);
    }
    text(label, x + w / 2, y + h / 2 + (size || 11) * 0.36, size || 11, lit ? C.green : C.white, true, 1);
}

// ================================================================== paint

function paint() {
    hits = [];
    var sx = box.rect[2] - box.rect[0], sy = box.rect[3] - box.rect[1];
    g.save();
    g.scale(sx / VW, sy / VH);
    vgrad(0, 0, VW, VH, C.shellTop, C.shellBottom, 0);
    strokeRect(0, 0, VW, VH, C.edge, 0, 1);
    drawHeader();
    drawGrid();
    if (ui.overlay === "note") drawNoteOverlay();
    else { drawSelected(); drawMods(); }
    drawFooter();
    g.restore();
}

function drawHeader() {
    text("AVO BOP", GRID_X, 17, 12, C.white, true, 0);
    text("BOPPAD › RYTM", GRID_X + 62, 17, 8, C.dim, false, 0);
    var t = now(), bop = bopStatus();
    led(176, 13, t - ui.inAt < LED_MS, C.green); text("IN", 184, 16, 8, C.dim, true, 0);
    led(206, 13, t - ui.outAt < LED_MS, C.green); text("OUT", 214, 16, 8, C.dim, true, 0);
    led(MID_X + 6, 13, bop.ok === true, bop.ok === false ? C.amber : C.green);
    if (bop.ok === false) rect(MID_X + 2, 9, 8, 8, C.amber, 8);
    text(fit(bop.text, 8, true, 128), MID_X + 14, 16, 8, bop.ok === false ? C.amber : C.dim, true, 0);
    text("MOD", MOD_X, 16, 8, C.dim, true, 0);
    text("SOURCE › DESTINATION", MOD_X + 50, 16, 8, C.faint, true, 0);
    text("DEPTH", MOD_X + MOD_W, 16, 8, C.faint, true, 2);
}

function drawGrid() {
    for (var i = 0; i < 12; i++) {
        var col = i % 4, row = Math.floor(i / 4);
        var x = GRID_X + col * (CELL_W + CELL_GAP), y = GRID_Y + row * (CELL_H + CELL_GAP);
        var inst = preset.instruments[i], held = engine.heldPerInst[i] > 0;
        keycap(x, y, CELL_W, CELL_H, INST_SHORT[i], preset.selected === i, 12);
        if (inst.triggerMode === "chromatic") text(noteName(inst.chromaticNote), x + CELL_W - 4, y + 10, 7, preset.selected === i ? C.green : C.dim, true, 2);
        if (preset.global.trackChannels[i] === 0) text("OFF", x + 4, y + 10, 7, C.amber, true, 0);
        if (held) rect(x + CELL_W / 2 - 8, y + CELL_H - 5, 16, 2, C.green, 1);
        hit("inst", x, y, CELL_W, CELL_H, i);
    }
}

function drawSelected() {
    var inst = preset.instruments[preset.selected], x = MID_X, mode = inst.triggerMode;
    rect(x, 24, MID_W, 100, C.recess, 3);
    text("SELECTED", x + 8, 36, 8, C.dim, true, 0);
    text(inst.id, x + 8, 62, 24, C.white, true, 0);
    var machine = inst.machine || "machine: any";
    text(fit(machine, 8, false, 70), x + MID_W - 8, 36, 8, C.dim, false, 2);
    var tgt = triggerTarget(preset, preset.selected);
    text(tgt.ch > 0 ? "trig ch " + tgt.ch : "trig ch OFF", x + MID_W - 8, 60, 9, tgt.ch > 0 ? C.label : C.amber, true, 2);
    text("TRIGGER", x + 8, 80, 8, C.dim, true, 0);
    segment(x + 8, 84, MID_W - 16, 15, ["NORMAL", "CHROMATIC"], mode === "chromatic" ? 1 : 0, "trigmode");
    var note = mode === "chromatic" ? inst.chromaticNote : inst.triggerNote;
    rect(x + 8, 104, MID_W - 16, 15, [0.03, 0.03, 0.035, 1], 2);
    text("‹", x + 16, 115, 11, C.label, true, 1);
    text("›", x + MID_W - 16, 115, 11, C.label, true, 1);
    text(noteName(note) + "  ·  " + note, x + MID_W / 2, 115, 9, mode === "chromatic" ? C.green : C.white, true, 1);
    hit("notestep", x + 8, 104, 20, 15, -1);
    hit("notestep", x + MID_W - 28, 104, 20, 15, 1);
    hit("noteopen", x + 28, 104, MID_W - 56, 15, 0);
}

function segment(x, y, w, h, labels, sel, id) {
    var cw = w / labels.length;
    rect(x, y, w, h, [0.03, 0.03, 0.035, 1], 2);
    for (var i = 0; i < labels.length; i++) {
        if (i === sel) { rect(x + i * cw + 1, y + 1, cw - 2, h - 2, C.greenDim, 2); strokeRect(x + i * cw + 1, y + 1, cw - 2, h - 2, C.green, 2, 1); }
        text(labels[i], x + i * cw + cw / 2, y + h / 2 + 3, 8, i === sel ? C.green : C.dim, true, 1);
        hit(id, x + i * cw, y, cw, h, i);
    }
}

function drawMods() {
    var instIndex = preset.selected, inst = preset.instruments[instIndex];
    for (var s = 0; s < SLOTS; s++) {
        var y = MOD_Y + s * MOD_STEP, slot = inst.mods[s], macro = engine.macros[s];
        var on = slot.enabled && macro.on;
        rect(MOD_X, y, MOD_W, MOD_H, C.recess, 3);
        led(MOD_X + 10, y + MOD_H / 2, on, C.green);
        hit("modtoggle", MOD_X, y, 22, MOD_H, s);
        text("MOD " + (s + 1), MOD_X + 22, y + 15, 9, on ? C.white : C.dim, true, 0);
        var summary = slotSummary(preset, instIndex, s);
        var dest = slot.dest ? resolveDest(preset, instIndex, slot) : null;
        var warn = dest && dest.ch < 1;
        if (warn) summary += "  (ch OFF)";
        text(fit(summary, 10, false, 196), MOD_X + 66, y + 15, 10, warn ? C.amber : (on ? C.label : C.dim), false, 0);
        hit("modedit", MOD_X + 22, y, 240, MOD_H, s);
        rect(MOD_X + 266, y + 8, 36, 6, [0.02, 0.02, 0.025, 1], 2);
        if (on) rect(MOD_X + 266, y + 8, Math.max(1, 36 * ui.meters[s]), 6, C.green, 2);
        text(Math.round(macro.depth * 100) + "%", MOD_X + MOD_W - 6, y + 15, 9, macro.on ? C.label : C.faint, true, 2);
        hit("moddepth", MOD_X + 304, y, 36, MOD_H, s);
    }
}

function drawNoteOverlay() {
    var instIndex = preset.selected, inst = preset.instruments[instIndex], x = MID_X, w = VW - MID_X - 10;
    var chromatic = inst.triggerMode === "chromatic", note = chromatic ? inst.chromaticNote : inst.triggerNote;
    rect(x, 24, w, 100, C.recess, 3);
    strokeRect(x, 24, w, 100, C.edge, 3, 1);
    text(inst.id + " · TRIGGER NOTE", x + 10, 38, 9, C.white, true, 0);
    segment(x + 150, 28, 150, 14, ["NORMAL", "CHROMATIC"], chromatic ? 1 : 0, "trigmode");
    text("DONE", x + w - 10, 38, 9, C.green, true, 2);
    hit("noteclose", x + w - 50, 26, 46, 16, 0);
    var lo = chromatic ? CHROMATIC_LO : 0, hi = chromatic ? CHROMATIC_HI : 127;
    var octLo = Math.floor(lo / 12), octHi = Math.floor(hi / 12);
    ui.octave = clamp(ui.octave, octLo, octHi);
    var kx = x + 40, ky = 50, kh = 58, whites = [0, 2, 4, 5, 7, 9, 11], blacks = [1, 3, -1, 6, 8, 10];
    text("‹", x + 22, ky + 34, 16, ui.octave > octLo ? C.label : C.faint, true, 1);
    hit("octave", x + 8, ky, 28, kh, -1);
    for (var i = 0; i < 7; i++) {
        var n = ui.octave * 12 + whites[i], inRange = n >= lo && n <= hi;
        rect(kx + i * KEY_W, ky, KEY_W - 2, kh, n === note ? C.green : (inRange ? C.ivory : C.faint), 2);
        if (whites[i] === 0) text("C" + ui.octave, kx + i * KEY_W + (KEY_W - 2) / 2, ky + kh - 5, 8, C.ebony, true, 1);
        if (inRange) hit("notekey", kx + i * KEY_W, ky + kh * 0.6, KEY_W - 2, kh * 0.4, n);
    }
    for (var b = 0; b < blacks.length; b++) {
        if (blacks[b] < 0) continue;
        var nb = ui.octave * 12 + blacks[b], bx = kx + (b + 1) * KEY_W - 8, inR = nb >= lo && nb <= hi;
        rect(bx, ky, 14, kh * 0.6, nb === note ? C.green : (inR ? C.ebony : C.faint), 2);
        if (inR) hit("notekey", bx, ky, 14, kh * 0.6, nb);
    }
    for (var j = 0; j < 7; j++) {   // white-key tops behind the black keys stay clickable
        var nw = ui.octave * 12 + whites[j];
        if (nw >= lo && nw <= hi) hit("notekey", kx + j * KEY_W, ky, KEY_W - 2, kh * 0.6, nw);
    }
    var ex = kx + 7 * KEY_W + 4;
    text("›", ex + 12, ky + 34, 16, ui.octave < octHi ? C.label : C.faint, true, 1);
    hit("octave", ex, ky, 28, kh, 1);
    var rx = ex + 44;
    text(noteName(note), rx, ky + 24, 22, chromatic ? C.green : C.white, true, 0);
    text("MIDI " + note, rx, ky + 40, 10, C.label, true, 0);
    var tgt = triggerTarget(preset, instIndex);
    text((tgt.ch > 0 ? "ch " + tgt.ch : "ch OFF") + (chromatic ? " · plays the Rytm's ACTIVE track" : " · track trigger"),
        rx, ky + 54, 8, chromatic ? C.amber : C.dim, false, 0);
    text(chromatic ? "Notes 12–59 (C1–B4), manual 8.6. Chromatic play must be on in the Sound." :
        "Default 0–11 = tracks 1–12 (manual C.8).", x + 10, 120, 8, C.dim, false, 0);
}

function drawFooter() {
    var y = FOOT_Y;
    rect(GRID_X, y, VW - 2 * GRID_X, 32, C.recess, 3);
    text("PRESET", GRID_X + 8, y + 12, 7, C.dim, true, 0);
    text(fit(preset.name, 10, true, 110) + (ui.saved ? "" : " •"), GRID_X + 8, y + 25, 10, C.white, true, 0);
    hit("export", GRID_X, y, 130, 32, 0);
    var st = outStatus();
    text("OUTPUT", 148, y + 12, 7, C.dim, true, 0);
    text(fit(st.text, 9, true, 300), 148, y + 25, 9, st.warn ? C.amber : C.label, true, 0);
    hit("outmode", 148, y, 300, 32, 0);
    var msgOn = now() - ui.messageAt < MESSAGE_MS;
    if (msgOn) text(fit(ui.message, 8, false, 150), 456, y + 19, 8, ui.warn ? C.amber : C.green, false, 0);
    var labels = ["SETUP", "EDIT", "EXPORT"], bx = VW - GRID_X - 3 * 50;
    for (var i = 0; i < labels.length; i++) {
        keycap(bx + i * 50 + 2, y + 6, 46, 20, labels[i], false, 8);
        hit("btn", bx + i * 50 + 2, y + 6, 46, 20, labels[i]);
    }
}

// ================================================================== input

function findHit(x, y) {
    var sx = VW / (box.rect[2] - box.rect[0]), sy = VH / (box.rect[3] - box.rect[1]), px = x * sx, py = y * sy;
    for (var i = hits.length - 1; i >= 0; i--) {
        var h = hits[i];
        if (px >= h.x && px < h.x + h.w && py >= h.y && py < h.y + h.h) return h;
    }
    return null;
}

/** Right-click arrives as ctrl (macOS) or as button 2; cmd-click is the fallback when Live keeps the right click. */
function onclick(x, y, button, cmd, shift, capslock, option, ctrl) {
    var h = findHit(x, y);
    if (!h) return;
    var secondary = ctrl || cmd || button === 2;
    var inst = preset.instruments[preset.selected];
    if (h.id === "inst") {
        outlet(0, "setparam", "inst", h.arg);   // the parameter echo selects (automation sees the change)
        if (secondary) { ui.overlay = "note"; ui.octave = noteOctave(h.arg); }
    } else if (h.id === "trigmode") {
        outlet(0, "setparam", "trig" + preset.selected, h.arg);
        ui.octave = noteOctaveFor(preset.selected, h.arg ? "chromatic" : "normal");
    } else if (h.id === "notestep") {
        stepNote(h.arg);
    } else if (h.id === "noteopen") {
        ui.overlay = "note"; ui.octave = noteOctave(preset.selected);
    } else if (h.id === "noteclose") {
        ui.overlay = null;
    } else if (h.id === "octave") {
        ui.octave += h.arg;
    } else if (h.id === "notekey") {
        setNote(preset.selected, h.arg);
    } else if (h.id === "modtoggle") {
        var wanted = !inst.mods[h.arg].enabled;
        edit("instruments." + preset.selected + ".mods." + h.arg + ".enabled", JSON.stringify(wanted));
        // a slot without source or destination cannot switch on: open it so one can be chosen
        if (wanted && !preset.instruments[preset.selected].mods[h.arg].enabled) openEditor(h.arg);
    } else if (h.id === "modedit") {
        openEditor(h.arg);
    } else if (h.id === "moddepth") {
        outlet(0, "setparam", "mon" + h.arg, engine.macros[h.arg].on ? 0 : 1);
    } else if (h.id === "btn") {
        if (h.arg === "EXPORT") outlet(0, "savedialog");
        else openEditor(h.arg === "SETUP" ? -1 : ui.editSlot);
    } else if (h.id === "outmode" || h.id === "export") {
        openEditor(-1);
    }
    ui.dirty = true;
}

function ondblclick(x, y, button, cmd, shift, capslock, option, ctrl) {
    var h = findHit(x, y);
    if (h && h.id === "inst") { ui.overlay = "note"; ui.octave = noteOctave(h.arg); ui.dirty = true; }
}

function onwheel(x, y, wheelX, wheelY) {
    var h = findHit(x, y);
    if (!h || wheelY === 0) return;
    var step = wheelY > 0 ? 1 : -1;
    if (h.id === "notestep" || h.id === "noteopen" || h.id === "notekey") stepNote(step);
    else if (h.id === "moddepth") outlet(0, "setparam", "mdep" + h.arg, clamp(Math.round(engine.macros[h.arg].depth * 100) + 5 * step, 0, 100));
    else if (h.id === "inst") outlet(0, "setparam", "inst", clamp(preset.selected - step, 0, 11));
}

function noteOctave(i) { return noteOctaveFor(i, preset.instruments[i].triggerMode); }

function noteOctaveFor(i, mode) {
    var inst = preset.instruments[i];
    return Math.floor((mode === "chromatic" ? inst.chromaticNote : inst.triggerNote) / 12);
}

function stepNote(step) {
    var inst = preset.instruments[preset.selected];
    setNote(preset.selected, (inst.triggerMode === "chromatic" ? inst.chromaticNote : inst.triggerNote) + step);
}

function setNote(i, n) {
    var inst = preset.instruments[i];
    if (inst.triggerMode === "chromatic") outlet(0, "setparam", "note" + i, clamp(n, CHROMATIC_LO, CHROMATIC_HI));
    else edit("instruments." + i + ".triggerNote", JSON.stringify(clamp(n, 0, 127)));
    ui.octave = Math.floor(clamp(n, 0, 127) / 12);
}

/** slot -1 = the SETUP page. */
function openEditor(slot) {
    if (slot >= 0) ui.editSlot = slot;
    ui.editorPage = slot < 0 ? "setup" : "slot";
    sendEditor();
    outlet(0, "openeditor", ui.editorPage);
}
