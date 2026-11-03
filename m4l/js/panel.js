// panel.js — the AVO BOP device face (jsui, mgraphics) and the owner of its state. build_device.py prepends core.js.
// Left: the BopPad's four physical quadrants A-D (click = edit that quadrant; lit while it receives MIDI). Centre: the
// 12 Rytm instruments (click = assign to the quadrant being edited). Right: that quadrant's four modulation slots.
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
var LINK_TIMEOUT_MS = 3500;    // AVO BOP Link reports its status every second
var LINK_FRAGMENT = 120;       // SysEx bytes per OSC message, both ways
var AUTOSAVE_NAME = "last-session.avobop.json";
var APP_DIR = "Documents/AVO BOP";      // shared with AVO BOP.app; install.sh creates it (Max js cannot)
var FILE_CHUNK = 16000;        // Max's File string calls are limited to 32767 characters
var EDGE_X = 10;
var PAD_CX = 88, PAD_CY = 77, PAD_R = 52, HUB_R = 13;   // the circular BopPad
var QUAD_ANGLES = [Math.PI, 1.5 * Math.PI, 0, 0.5 * Math.PI];  // wedge start angles, clockwise: A top-left, B top-right, C bottom-right, D bottom-left
var QUAD_GLOW_MS = 180;        // a quadrant glows this long after each message it receives
var GRID_X = 180, GRID_Y = 26, CELL_W = 50, CELL_H = 22, CELL_GAP = 4, CELL_VGAP = 3;
var STRIP_Y = 101, STRIP_W = 212;
var MOD_X = 404, MOD_Y = 24, MOD_H = 22, MOD_STEP = 25, MOD_W = 346;
var FOOT_Y = 131;
var KEY_W = 26;                // note overlay: white key width

var C = {    // the BopPad Editor's palette (boppad.js); accent = the edited quadrant's colour, set by setAccent()
    shellTop: PAD_GREYS.window, shellBottom: PAD_GREYS.window, edge: PAD_GREYS.border,
    recess: [0.215, 0.215, 0.215, 1], key: PAD_GREYS.window, keyHi: PAD_GREYS.window,
    keyLo: PAD_GREYS.window, white: [1, 1, 1, 1], label: [0.86, 0.86, 0.86, 1],
    dim: [0.60, 0.60, 0.60, 1], faint: [0.40, 0.40, 0.40, 1], accent: PAD_QUAD_COLORS[1],
    accentDim: padAccent(1).dim, accentGlow: padAccent(1).glow, amber: [0.996, 0.824, 0.196, 1],
    red: [1.0, 0.33, 0.25, 1], ledOff: [0.27, 0.27, 0.27, 1], ivory: [0.92, 0.92, 0.925, 1], ebony: [0.10, 0.10, 0.11, 1],
    well: [0.12, 0.12, 0.12, 1]
};

function setAccent(q) { var a = padAccent(q); C.accent = a.accent; C.accentDim = a.dim; C.accentGlow = a.glow; }

var preset = defaultPreset();
var engine = createState(preset);
var parser = createParser();
var ui = {
    ready: false, active: true, overlay: null, editSlot: 0, octave: 3, inAt: -1e9, outAt: -1e9, rytmAt: -1e9,
    message: "", messageAt: -1e9, warn: false, meters: [0, 0, 0, 0], midiTo: null, midiToCh: null, midiFrom: null,
    inPorts: null, helpers: {}, unrouted: {}, dirty: true, changedAt: -1e9, saved: true, monitor: [],
    quadInAt: [-1e9, -1e9, -1e9, -1e9]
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
    linkChanged();
    if (ui.dirty || now() - ui.inAt < QUAD_GLOW_MS + FRAME_MS || now() - ui.outAt < 2 * LED_MS || now() - ui.messageAt < MESSAGE_MS + 100) {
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
    var routed = routeInput(engine, msg);
    if (routed.quad >= 0) ui.quadInAt[routed.quad] = ui.inAt;
    if (routed.out.length) dispatch(routed.out);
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
    if (m.quad !== preset.selected || m.slot === undefined) return;
    var p = PARAMS[m.dest], top = p.encoding.type === "cc" ? p.range[1] : 16383;
    ui.meters[m.slot] = top > 0 ? m.value / top : 0;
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

/** Pushes the preset's parameter-backed fields to the Live parameters (preset import / autosave restore). */
function pushAllParams() {
    for (var q = 0; q < 4; q++) {
        var quad = preset.quadrants[q];
        outlet(0, "setparam", "inst" + q, quad.instrument);
        outlet(0, "setparam", "trig" + q, quad.triggerMode === "chromatic" ? 1 : 0);
        outlet(0, "setparam", "note" + q, quad.chromaticNote);
    }
}

/** Echo of a Live parameter: "param <name> <value>". The parameters are the truth for these fields:
 *  inst0-3 / trig0-3 / note0-3 = quadrant A-D's instrument, trigger mode and chromatic note; mon/mdep/mlo/mhi0-3 = slot macros. */
function param(name, value) {
    var m, before = JSON.stringify([preset.quadrants, engine.macros]);
    if ((m = /^inst(\d)$/.exec(name))) {
        assignInstrument(engine, +m[1], clamp(Math.round(value), 0, 11));
    } else if ((m = /^trig(\d)$/.exec(name))) {
        preset.quadrants[+m[1]].triggerMode = value >= 0.5 ? "chromatic" : "normal";
    } else if ((m = /^note(\d)$/.exec(name))) {
        preset.quadrants[+m[1]].chromaticNote = clamp(Math.round(value), CHROMATIC_LO, CHROMATIC_HI);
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
    if (JSON.stringify([preset.quadrants, engine.macros]) !== before) changed(false);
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
    if (res.preset.target !== "rytm") { say("That preset is for the " + targetOf(res.preset).label + ", not the Rytm", true); return false; }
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
        helpers: helperList(), midiTo: ui.midiTo, midiToCh: ui.midiToCh, pad: padView() }));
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
    if (path.indexOf("@pad.") === 0) { padCommand(path.substring(5), value); return; }
    var res = applyEdit(preset, path, value);
    if (!res.ok) { say(res.errors[0] || "Edit refused", true); sendEditor(); return; }
    // swapped in place: held notes keep sounding and still end on the Rytm note they started (core.js active map)
    preset = res.preset;
    engine.preset = preset;
    if (/^quadrants\.\d\.(instrument|triggerMode|chromaticNote)$/.test(path)) pushAllParams();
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

// ================================================================== BopPad link (AVO BOP Link helper, docs/LINK.md)
// The helper relays SysEx because Live filters it. The pad's edit buffer (pad.fields) is what it plays now; stored
// slots 1-4 are read with one request (five dumps: edit buffer first). With follow on, every change of the edit buffer
// rewrites AVO BOP's input profile and quadrant channels (padToInput), so the two never disagree.

var pad = { link: false, port: "", statusAt: -1e9, fields: padTemplate(0), slots: [null, null, null, null],
    expect: 0, dest: 1, quad: 0, follow: true, all: false, fromPad: false, edited: false, shown: false, incoming: null };

function linkUp() { return pad.link && now() - pad.statusAt < LINK_TIMEOUT_MS; }

/** Called on every status and every frame: reads the pad when it appears, redraws both UIs when the link changes. */
function linkChanged() {
    var up = linkUp();
    if (up === pad.shown) return;
    pad.shown = up;
    if (up) padRead();
    ui.dirty = true;
    sendEditor();
}

/** SysEx goes to the link in fragments: small UDP packets for [udpsend] (docs/LINK.md). */
function padSend(bytes) {
    for (var i = 0; i < bytes.length; i += LINK_FRAGMENT) outlet(0, ["link", "/sysex"].concat(bytes.slice(i, i + LINK_FRAGMENT)));
}

function padRead() {
    if (!linkUp()) { say("AVO BOP Link: no BopPad", true); return; }
    pad.expect = PAD_SLOTS + 1;
    padSend(padRequestPresets());
}

/** udpreceive: "link /status <connected> <port>" and "link /sysex <bytes…>". */
function link(address) {
    var args = arrayfromargs(arguments).slice(1);
    if (address === "/status") {
        pad.link = args[0] === 1;
        pad.port = args.length > 1 ? String(args.slice(1).join(" ")) : "";
        pad.statusAt = now();
        linkChanged();
    } else if (address === "/sysex") {
        if (args[0] === 0xF0) pad.incoming = [];
        if (!pad.incoming) return;
        pad.incoming = pad.incoming.concat(args);
        if (args[args.length - 1] === 0xF7) { var whole = pad.incoming; pad.incoming = null; padDump(whole); }
    }
}

function padDump(bytes) {
    var d = padParseDump(bytes);
    if (!d) return;
    var index = pad.expect > 0 ? PAD_SLOTS + 1 - pad.expect : 0;   // unrequested dumps are the edit buffer
    if (pad.expect > 0) pad.expect--;
    if (index === 0) { pad.fields = d.fields; pad.fromPad = true; pad.edited = false; padFollow(); }
    else pad.slots[index - 1] = d.fields;
    if (pad.expect === 0) say("Read the BopPad: edit buffer + 4 slots", false);
    sendEditor();
}

/** Copies what the pad sends into the input profile and quadrant channels (only when something differs). */
function padFollow() {
    if (!pad.follow) return;
    var got = padToInput(pad.fields), draft = clone(preset);
    for (var s = 0; s < PAD_INPUT_SOURCES.length; s++) {
        var name = PAD_INPUT_SOURCES[s];
        draft.global.input[name] = { type: got.input[name].type, cc: got.input[name].cc };
    }
    for (var q = 0; q < 4; q++) { draft.quadrants[q].channel = got.channels[q]; draft.quadrants[q].note = got.notes[q]; }
    if (JSON.stringify(draft) === JSON.stringify(preset)) return;
    var res = validatePreset(draft);
    if (!res.ok || res.errors.length) { say("BopPad preset not usable: " + (res.errors[0] || "invalid"), true); return; }
    preset = res.preset;
    engine.preset = preset;
    say("Input follows the BopPad", false);
    changed(true);
}

/** Changes the edit buffer here and, live, on the pad (the BopPad Editor's single-field edits). */
function padEdit(changes) {
    if (!changes.length) return;
    pad.fields = padApply(pad.fields, changes);
    pad.edited = true;
    if (linkUp()) for (var i = 0; i < changes.length; i++) padSend(padEditMessage(changes[i][0], changes[i][1]));
    padFollow();
    sendEditor();
}

/** "@pad…" commands from the editor's BOPPAD page. */
function padCommand(cmd, value) {
    if (cmd === "set") {
        var qs = pad.all ? [0, 1, 2, 3] : [value.q], changes = [];
        for (var i = 0; i < qs.length; i++) changes = changes.concat(padChanges(pad.fields, value.what, qs[i], value.n, value.value));
        padEdit(changes);
        return;
    }
    if (cmd === "quad") pad.quad = clamp(value, 0, 3);
    else if (cmd === "dest") pad.dest = clamp(value, 1, PAD_SLOTS);
    else if (cmd === "follow") { pad.follow = !!value; padFollow(); }
    else if (cmd === "all") pad.all = !!value;
    else if (cmd === "read") { padRead(); return; }
    else if (cmd === "load") {             // a stored slot into the edit buffer, heard at once (not stored)
        var slot = pad.slots[clamp(value, 1, PAD_SLOTS) - 1];
        if (!slot) { say("Slot " + value + " not read yet", true); return; }
        pad.fields = slot.slice();
        pad.edited = false;
        if (linkUp()) padSend(padPresetMessage(pad.fields, 0));
        padFollow();
    } else if (cmd === "store") {          // SEND TO BOPPAD: the edit buffer into the destination slot
        if (!linkUp()) { say("AVO BOP Link: no BopPad", true); return; }
        padSend(padPresetMessage(pad.fields, pad.dest));
        pad.slots[pad.dest - 1] = padApply(pad.fields, [[0, pad.dest]]);
        pad.edited = false;
        say("Stored on BopPad slot " + pad.dest, false);
    } else if (cmd === "match") {          // make the pad send what AVO BOP's input page expects
        padEdit(padDiff(pad.fields, padFromInput(pad.fields, preset)));
        say("BopPad matched to AVO BOP input", false);
        return;
    }
    sendEditor();
}

function padView() {
    var names = [];
    for (var i = 0; i < PAD_SLOTS; i++) names.push(pad.slots[i] ? (padName(pad.slots[i]) || "on device " + (i + 1)) : null);
    return { link: linkUp(), port: pad.port, fields: pad.fields, slots: names, dest: pad.dest, quad: pad.quad,
        follow: pad.follow, all: !!pad.all, fromPad: pad.fromPad, edited: pad.edited, reading: pad.expect > 0 };
}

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

/** align: 0 left, 1 centre, 2 right. Returns the text width. */
function text(s, x, y, size, c, bold, align) {
    g.select_font_face(bold ? PAD_FONT.bold : PAD_FONT.regular);
    g.set_font_size(size);
    var w = g.text_measure(String(s))[0];
    color(c);
    g.move_to(align === 1 ? x - w / 2 : (align === 2 ? x - w : x), y);
    g.show_text(String(s));
    return w;
}

/** Shortens s with an ellipsis until it fits maxW. */
function fit(s, size, bold, maxW) {
    g.select_font_face(bold ? PAD_FONT.bold : PAD_FONT.regular);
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

/** A BopPad Editor button: flat, thin light border; lit = filled with the quadrant's colour. */
function keycap(x, y, w, h, label, lit, size) {
    rect(x, y, w, h, lit ? C.accent : C.key, 1);
    strokeRect(x, y, w, h, lit ? C.white : C.label, 1, 1);
    text(label, x + w / 2, y + h / 2 + (size || 11) * 0.36, size || 11, C.white, lit, 1);
}


// ================================================================== paint

function paint() {
    hits = [];
    var sx = box.rect[2] - box.rect[0], sy = box.rect[3] - box.rect[1];
    g.save();
    g.scale(sx / VW, sy / VH);
    setAccent(preset.selected);
    rect(0, 0, VW, VH, C.shellTop);
    strokeRect(0, 0, VW, VH, C.edge, 0, 1);
    drawHeader();
    drawPad();
    if (ui.overlay === "note") drawNoteOverlay();
    else { drawGrid(); drawStrip(); drawMods(); }
    drawFooter();
    g.restore();
}

function quad() { return preset.quadrants[preset.selected]; }

function drawHeader() {
    g.select_font_face(PAD_FONT.light);
    g.set_font_size(17);
    color(C.white);
    g.move_to(EDGE_X, 19);
    g.show_text("AVO BOP");
    var t = now(), bop = bopStatus(), up = linkUp();
    led(110, 13, t - ui.inAt < LED_MS, C.accent); text("IN", 117, 16, 8, C.dim, true, 0);
    led(140, 13, t - ui.outAt < LED_MS, C.accent); text("OUT", 147, 16, 8, C.dim, true, 0);
    led(GRID_X + 4, 13, bop.ok === true, bop.ok === false ? C.amber : C.accent);
    text(fit(bop.text, 8, true, 100), GRID_X + 12, 16, 8, bop.ok === false ? C.amber : C.dim, true, 0);
    led(GRID_X + 116, 13, up, C.accent);
    text(up ? "LINK" : "NO LINK", GRID_X + 124, 16, 8, up ? C.label : C.faint, true, 0);
    hit("link", GRID_X + 110, 4, 60, 16, 0);
    if (ui.overlay === "note") return;
    text("PAD " + quad().id + " MODS", MOD_X, 16, 8, C.dim, true, 0);
    text("SOURCE › DESTINATION", MOD_X + 76, 16, 8, C.faint, true, 0);
    text("DEPTH", MOD_X + MOD_W, 16, 8, C.faint, true, 2);
}

/** The BopPad seen from above: four 90° quadrants around a hub, A-D clockwise from the top left. */
function wedge(q, r) {
    var a = QUAD_ANGLES[q];
    g.move_to(PAD_CX, PAD_CY);
    g.arc(PAD_CX, PAD_CY, r, a, a + Math.PI / 2);
    g.close_path();
}

function drawPad() {
    var t = now();
    rect(PAD_CX - PAD_R - 4, PAD_CY - PAD_R - 4, 2 * PAD_R + 8, 2 * PAD_R + 8, C.well, 2 * PAD_R + 8);
    for (var q = 0; q < 4; q++) {
        var quadQ = preset.quadrants[q], sel = q === preset.selected;
        var glow = Math.max(0, 1 - (t - ui.quadInAt[q]) / QUAD_GLOW_MS), held = engine.heldPerQuad[q] > 0;
        var qc = PAD_QUAD_COLORS[q];
        color(PAD_GREYS.inner);
        wedge(q, PAD_R);
        g.fill();
        color([qc[0], qc[1], qc[2], sel ? 0.55 : 0.16]);
        wedge(q, PAD_R);
        g.fill();
        if (glow > 0 || held) {
            color([qc[0], qc[1], qc[2], held ? Math.max(0.6, glow) : glow]);
            wedge(q, PAD_R);
            g.fill();
        }
        var mid = QUAD_ANGLES[q] + Math.PI / 4, lx = PAD_CX + Math.cos(mid) * PAD_R * 0.58, ly = PAD_CY + Math.sin(mid) * PAD_R * 0.58;
        text(quadQ.id, lx, ly - 5, 8, sel ? C.white : qc, true, 1);
        text(INSTRUMENTS[quadQ.instrument], lx, ly + 8, 12, sel || glow > 0.3 ? C.white : C.label, true, 1);
        if (quadQ.triggerMode === "chromatic") text(noteName(quadQ.chromaticNote), lx, ly + 17, 7, sel ? C.white : qc, true, 1);
        var hx = Math.cos(mid) >= 0 ? PAD_CX : PAD_CX - PAD_R, hy = Math.sin(mid) >= 0 ? PAD_CY : PAD_CY - PAD_R;
        hit("quad", hx, hy, PAD_R, PAD_R, q);
    }
    color(C.shellTop);        // the dividing cross and the hub, as on the hardware
    g.set_line_width(3);
    g.move_to(PAD_CX - PAD_R, PAD_CY); g.line_to(PAD_CX + PAD_R, PAD_CY);
    g.move_to(PAD_CX, PAD_CY - PAD_R); g.line_to(PAD_CX, PAD_CY + PAD_R);
    g.stroke();
    color(C.white);           // the edited quadrant's outline goes over the cross, under the hub
    g.set_line_width(2);
    wedge(preset.selected, PAD_R - 1);
    g.stroke();
    rect(PAD_CX - HUB_R, PAD_CY - HUB_R, 2 * HUB_R, 2 * HUB_R, C.recess, 2 * HUB_R);
    strokeRect(PAD_CX - HUB_R, PAD_CY - HUB_R, 2 * HUB_R, 2 * HUB_R, C.edge, 2 * HUB_R, 1);
    text("BOP", PAD_CX, PAD_CY + 3, 7, C.faint, true, 1);
}

/** Quadrant letters using each instrument, e.g. "AC". */
function quadsOn(instIndex) {
    var s = "";
    for (var q = 0; q < 4; q++) if (preset.quadrants[q].instrument === instIndex) s += QUADRANTS[q];
    return s;
}

function drawGrid() {
    var assigned = quad().instrument;
    for (var i = 0; i < 12; i++) {
        var col = i % 4, row = Math.floor(i / 4);
        var x = GRID_X + col * (CELL_W + CELL_GAP), y = GRID_Y + row * (CELL_H + CELL_VGAP);
        keycap(x, y, CELL_W, CELL_H, INSTRUMENTS[i], assigned === i, 11);
        var tags = quadsOn(i);
        for (var k = tags.length - 1, tx = x + CELL_W - 3; k >= 0; k--) {
            var tq = QUADRANTS.indexOf(tags.charAt(k));
            tx -= text(tags.charAt(k), tx, y + 8, 7, assigned === i ? C.white : PAD_QUAD_COLORS[tq], true, 2) + 1;
        }
        if (preset.global.trackChannels[i] === 0) text("OFF", x + 3, y + 8, 7, C.amber, true, 0);
        hit("inst", x, y, CELL_W, CELL_H, i);
    }
}

/** Under the instruments: the edited quadrant's trigger mode and note, its input channel and its trigger channel. */
function drawStrip() {
    var qd = quad(), x = GRID_X, y = STRIP_Y, chromatic = qd.triggerMode === "chromatic", tgt = triggerTarget(preset, preset.selected);
    rect(x, y, STRIP_W, 27, C.recess, 3);
    text("PAD " + qd.id + " › " + INSTRUMENTS[qd.instrument], x + 6, y + 10, 8, C.white, true, 0);
    var info = "in ch " + qd.channel + (qd.note >= 0 ? " · note " + qd.note : "") + "  ·  " + (tgt.ch > 0 ? "trig ch " + tgt.ch : "trig ch OFF");
    text(info, x + STRIP_W - 6, y + 10, 7, tgt.ch > 0 ? C.dim : C.amber, true, 2);
    hit("inch", x + 110, y, STRIP_W - 110, 12, 0);
    segment(x + 4, y + 13, 96, 12, ["NORMAL", "CHROM"], chromatic ? 1 : 0, "trigmode");
    var note = chromatic ? qd.chromaticNote : normalNote(preset, qd);
    var nx = x + 106, nw = STRIP_W - 110;
    rect(nx, y + 13, nw, 12, C.well, 2);
    text("‹", nx + 7, y + 22, 10, C.label, true, 1);
    text("›", nx + nw - 7, y + 22, 10, C.label, true, 1);
    text(noteName(note) + " · " + note + (!chromatic && qd.triggerNote === AUTO_NOTE ? " auto" : ""), nx + nw / 2, y + 22, 8,
        chromatic ? C.accent : C.white, true, 1);
    hit("notestep", nx, y + 13, 16, 12, -1);
    hit("notestep", nx + nw - 16, y + 13, 16, 12, 1);
    hit("noteopen", nx + 16, y + 13, nw - 32, 12, 0);
}

function segment(x, y, w, h, labels, sel, id) {
    var cw = w / labels.length;
    rect(x, y, w, h, C.well, 1);
    for (var i = 0; i < labels.length; i++) {
        if (i === sel) { rect(x + i * cw + 1, y + 1, cw - 2, h - 2, C.accent, 1); strokeRect(x + i * cw + 1, y + 1, cw - 2, h - 2, C.white, 1, 1); }
        text(labels[i], x + i * cw + cw / 2, y + h / 2 + 3, 7, i === sel ? C.white : C.dim, true, 1);
        hit(id, x + i * cw, y, cw, h, i);
    }
}

function drawMods() {
    var q = preset.selected, qd = quad();
    for (var s = 0; s < SLOTS; s++) {
        var y = MOD_Y + s * MOD_STEP, slot = qd.mods[s], macro = engine.macros[s];
        var on = slot.enabled && macro.on;
        rect(MOD_X, y, MOD_W, MOD_H, C.recess, 3);
        led(MOD_X + 10, y + MOD_H / 2, on, C.accent);
        hit("modtoggle", MOD_X, y, 22, MOD_H, s);
        text("MOD " + (s + 1), MOD_X + 22, y + 15, 9, on ? C.white : C.dim, true, 0);
        var summary = slotSummary(preset, q, s);
        var dest = slot.dest ? resolveDest(preset, q, slot) : null;
        var warn = dest && dest.ch < 1;
        if (warn) summary += "  (ch OFF)";
        text(fit(summary, 10, false, 200), MOD_X + 66, y + 15, 10, warn ? C.amber : (on ? C.label : C.dim), false, 0);
        hit("modedit", MOD_X + 22, y, 246, MOD_H, s);
        rect(MOD_X + 272, y + 8, 34, 6, C.well, 2);
        if (on) rect(MOD_X + 272, y + 8, Math.max(1, 34 * ui.meters[s]), 6, C.accent, 2);
        text(Math.round(macro.depth * 100) + "%", MOD_X + MOD_W - 6, y + 15, 9, macro.on ? C.label : C.faint, true, 2);
        hit("moddepth", MOD_X + 308, y, 38, MOD_H, s);
    }
}

function drawNoteOverlay() {
    var q = preset.selected, qd = quad(), x = GRID_X, w = VW - GRID_X - EDGE_X;
    var chromatic = qd.triggerMode === "chromatic", note = chromatic ? qd.chromaticNote : normalNote(preset, qd);
    rect(x, 24, w, 104, C.recess, 3);
    strokeRect(x, 24, w, 104, C.edge, 3, 1);
    text("PAD " + qd.id + " › " + INSTRUMENTS[qd.instrument] + " · TRIGGER NOTE", x + 10, 38, 9, C.white, true, 0);
    segment(x + 190, 28, 150, 14, ["NORMAL", "CHROMATIC"], chromatic ? 1 : 0, "trigmode");
    if (!chromatic) {
        var auto = qd.triggerNote === AUTO_NOTE;
        rect(x + 350, 28, 70, 14, auto ? C.accent : C.well, 1);
        text("TRACK NOTE", x + 385, 38, 7, auto ? C.white : C.dim, true, 1);
        hit("noteauto", x + 350, 28, 70, 14, 0);
    }
    text("DONE", x + w - 10, 38, 9, C.accent, true, 2);
    hit("noteclose", x + w - 50, 26, 46, 16, 0);
    var lo = chromatic ? CHROMATIC_LO : 0, hi = chromatic ? CHROMATIC_HI : 127;
    var octLo = Math.floor(lo / 12), octHi = Math.floor(hi / 12);
    ui.octave = clamp(ui.octave, octLo, octHi);
    var kx = x + 40, ky = 50, kh = 58, whites = [0, 2, 4, 5, 7, 9, 11], blacks = [1, 3, -1, 6, 8, 10];
    text("‹", x + 22, ky + 34, 16, ui.octave > octLo ? C.label : C.faint, true, 1);
    hit("octave", x + 8, ky, 28, kh, -1);
    for (var i = 0; i < 7; i++) {
        var n = ui.octave * 12 + whites[i], inRange = n >= lo && n <= hi;
        rect(kx + i * KEY_W, ky, KEY_W - 2, kh, n === note ? C.accent : (inRange ? C.ivory : C.faint), 2);
        if (whites[i] === 0) text("C" + ui.octave, kx + i * KEY_W + (KEY_W - 2) / 2, ky + kh - 5, 8, C.ebony, true, 1);
        if (inRange) hit("notekey", kx + i * KEY_W, ky + kh * 0.6, KEY_W - 2, kh * 0.4, n);
    }
    for (var b = 0; b < blacks.length; b++) {
        if (blacks[b] < 0) continue;
        var nb = ui.octave * 12 + blacks[b], bx = kx + (b + 1) * KEY_W - 8, inR = nb >= lo && nb <= hi;
        rect(bx, ky, 14, kh * 0.6, nb === note ? C.accent : (inR ? C.ebony : C.faint), 2);
        if (inR) hit("notekey", bx, ky, 14, kh * 0.6, nb);
    }
    for (var j = 0; j < 7; j++) {   // white-key tops between the black keys stay clickable
        var nw = ui.octave * 12 + whites[j];
        if (nw >= lo && nw <= hi) hit("notekey", kx + j * KEY_W, ky, KEY_W - 2, kh * 0.6, nw);
    }
    var ex = kx + 7 * KEY_W + 4;
    text("›", ex + 12, ky + 34, 16, ui.octave < octHi ? C.label : C.faint, true, 1);
    hit("octave", ex, ky, 28, kh, 1);
    var rx = ex + 44, tgt = triggerTarget(preset, q);
    text(noteName(note), rx, ky + 24, 22, chromatic ? C.accent : C.white, true, 0);
    text("MIDI " + note, rx, ky + 40, 10, C.label, true, 0);
    text((tgt.ch > 0 ? "ch " + tgt.ch : "ch OFF") + (chromatic ? " · plays the Rytm's ACTIVE track" : " · track trigger"),
        rx, ky + 54, 8, chromatic ? C.amber : C.dim, false, 0);
    text(chromatic ? "Notes 12–59 (C1–B4), manual 8.6. Chromatic play must be on in the Sound." :
        "TRACK NOTE = the instrument's own note (BD 0 … CB 11, manual C.8).", x + 10, 122, 8, C.dim, false, 0);
}

function drawFooter() {
    var y = FOOT_Y;
    rect(EDGE_X, y, VW - 2 * EDGE_X, 32, C.recess, 3);
    text("PRESET", EDGE_X + 8, y + 12, 7, C.dim, true, 0);
    text(fit(preset.name, 10, true, 110) + (ui.saved ? "" : " •"), EDGE_X + 8, y + 25, 10, C.white, true, 0);
    hit("export", EDGE_X, y, 150, 32, 0);
    var st = outStatus();
    text("OUTPUT", GRID_X, y + 12, 7, C.dim, true, 0);
    text(fit(st.text, 9, true, 290), GRID_X, y + 25, 9, st.warn ? C.amber : C.label, true, 0);
    hit("outmode", GRID_X, y, 290, 32, 0);
    if (now() - ui.messageAt < MESSAGE_MS) text(fit(ui.message, 8, false, 140), 476, y + 19, 8, ui.warn ? C.amber : C.accent, false, 0);
    var labels = ["SETUP", "EDIT", "EXPORT"], bx = VW - EDGE_X - 3 * 50;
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

function selectForEdit(q) {
    if (selectQuadrant(engine, q)) { ui.meters = [0, 0, 0, 0]; changed(true); }
}

/** Right-click arrives as ctrl (macOS) or as button 2; cmd-click is the fallback when Live keeps the right click. */
function onclick(x, y, button, cmd, shift, capslock, option, ctrl) {
    var h = findHit(x, y);
    if (!h) return;
    var secondary = ctrl || cmd || button === 2, q = preset.selected, qd = quad();
    if (h.id === "quad") {
        selectForEdit(h.arg);
        if (secondary) openNotes();
    } else if (h.id === "inst") {
        outlet(0, "setparam", "inst" + q, h.arg);   // the parameter echo assigns (automation sees the change)
        if (secondary) openNotes();
    } else if (h.id === "trigmode") {
        outlet(0, "setparam", "trig" + q, h.arg);
        ui.octave = Math.floor((h.arg ? qd.chromaticNote : normalNote(preset, qd)) / 12);
    } else if (h.id === "notestep") {
        stepNote(h.arg);
    } else if (h.id === "noteopen") {
        openNotes();
    } else if (h.id === "noteclose") {
        ui.overlay = null;
    } else if (h.id === "noteauto") {
        edit("quadrants." + q + ".triggerNote", JSON.stringify(AUTO_NOTE));
    } else if (h.id === "octave") {
        ui.octave += h.arg;
    } else if (h.id === "notekey") {
        setNote(h.arg);
    } else if (h.id === "modtoggle") {
        var wanted = !qd.mods[h.arg].enabled;
        edit("quadrants." + q + ".mods." + h.arg + ".enabled", JSON.stringify(wanted));
        // a slot without source or destination cannot switch on: open it so one can be chosen
        if (wanted && !quad().mods[h.arg].enabled) openEditor(h.arg);
    } else if (h.id === "modedit") {
        openEditor(h.arg);
    } else if (h.id === "moddepth") {
        outlet(0, "setparam", "mon" + h.arg, engine.macros[h.arg].on ? 0 : 1);
    } else if (h.id === "inch") {
        openEditor(-2);
    } else if (h.id === "link") {
        openEditor(-3);
    } else if (h.id === "btn") {
        if (h.arg === "EXPORT") outlet(0, "savedialog");
        else openEditor(h.arg === "SETUP" ? -1 : ui.editSlot);
    } else if (h.id === "outmode" || h.id === "export") {
        openEditor(-1);
    }
    ui.dirty = true;
}

function ondblclick(x, y) {
    var h = findHit(x, y);
    if (h && (h.id === "quad" || h.id === "inst")) openNotes();
}

function onwheel(x, y, wheelX, wheelY) {
    var h = findHit(x, y), q = preset.selected;
    if (!h || wheelY === 0) return;
    var step = wheelY > 0 ? 1 : -1;
    if (h.id === "notestep" || h.id === "noteopen" || h.id === "notekey") stepNote(step);
    else if (h.id === "moddepth") outlet(0, "setparam", "mdep" + h.arg, clamp(Math.round(engine.macros[h.arg].depth * 100) + 5 * step, 0, 100));
    else if (h.id === "inst") outlet(0, "setparam", "inst" + q, clamp(quad().instrument - step, 0, 11));
    else if (h.id === "quad") selectForEdit(clamp(q - step, 0, 3));
    else if (h.id === "inch") edit("quadrants." + q + ".channel", JSON.stringify(clamp(quad().channel + step, 1, 16)));
}

function openNotes() {
    var qd = quad();
    ui.overlay = "note";
    ui.octave = Math.floor((qd.triggerMode === "chromatic" ? qd.chromaticNote : normalNote(preset, qd)) / 12);
    ui.dirty = true;
}

function stepNote(step) {
    var qd = quad();
    setNote((qd.triggerMode === "chromatic" ? qd.chromaticNote : normalNote(preset, qd)) + step);
}

function setNote(n) {
    var q = preset.selected, qd = quad();
    if (qd.triggerMode === "chromatic") outlet(0, "setparam", "note" + q, clamp(n, CHROMATIC_LO, CHROMATIC_HI));
    else edit("quadrants." + q + ".triggerNote", JSON.stringify(clamp(n, 0, 127)));
    ui.octave = Math.floor(clamp(n, 0, 127) / 12);
}

/** slot -1 = the SETUP page, -2 = the INPUT page (quadrant channels), -3 = the BOPPAD page. */
function openEditor(slot) {
    if (slot >= 0) ui.editSlot = slot;
    ui.editorPage = ["boppad", "input", "setup"][slot + 3] || "slot";
    sendEditor();
    outlet(0, "openeditor", ui.editorPage);
}
