// panel.js — the AVO BOP device face (jsui, mgraphics) and the owner of its state. build_device.py prepends core.js,
// boppad.js and syntrx.js. The header tabs pick the DEVICE the pad plays: ANALOG RYTM, SYNTRX II or D-THING; each keeps
// its own preset in `bank`, so switching never loses a configuration.
// Left: the BopPad's four physical quadrants A-D (click = edit that quadrant; lit while it receives MIDI). Centre: the
// Rytm instruments / D-Thing steps (click = assign to the quadrant being edited), or for the SYNTRX the joystick panel.
// Right: that quadrant's four modulation slots.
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
var TAB_X = MOD_X + 66, TAB_W = 222;   // device tabs in the header, between the MODS title and DEPTH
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

var SESSION_FORMAT = "avobop.session";   // the Live set blob and the autosave: every device's preset + the active one
var JOY_CX = GRID_X + 50, JOY_CY = 76, JOY_R = 46;   // SYNTRX joystick panel (replaces the instrument grid)
var JOY_COL = GRID_X + 108;

var bank = { rytm: defaultPreset("rytm"), syntrx: syntrxFactory(0), dthing: defaultPreset("dthing") };
var device = "rytm";
var preset = bank.rytm;
var engine = createState(preset);             // Rytm and D-Thing (core.js)
var xy = createXYState(bank.syntrx, engine.macros);   // SYNTRX II (syntrx.js); the Mod 1-4 macros are shared
var parser = createParser();
var ui = {
    ready: false, active: true, overlay: null, editSlot: 0, octave: 3, inAt: -1e9, outAt: -1e9, rytmAt: -1e9,
    message: "", messageAt: -1e9, warn: false, meters: [0, 0, 0, 0], midiTo: null, midiToCh: null, midiFrom: null,
    inPorts: null, helpers: {}, unrouted: {}, dirty: true, changedAt: -1e9, saved: true, monitor: [],
    quadInAt: [-1e9, -1e9, -1e9, -1e9], axisAt: { x: -1e9, y: -1e9 }, noteAt: -1e9
};
var hits = [];
var smoothTask = null;
var xyTask = null;
var autosaveTask = null;

function isXY() { return device === SYNTRX; }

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
    xyTask = new Task(xyStepTask, this);
    xyTask.interval = SMOOTH_TICK_MS;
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

/** SYNTRX processors (envelopes, slews, returns, smoothing, rate-limited CCs): runs only while something moves. */
function xyStepTask() {
    dispatch(xyTick(xy, now()));
    if (!xy.busy) xyTask.cancel();
    ui.dirty = true;
}

function xyKick() {
    if (!isXY()) return;
    dispatch(xyTick(xy, now()));
    if (xy.busy && xyTask) xyTask.repeat();
}

function isEmpty(obj) { for (var k in obj) if (obj.hasOwnProperty(k)) return false; return true; }

/** Ends everything the active device is playing: notes, and for the SYNTRX the joystick goes back to the centre. */
function panic() { return isXY() ? xyRecenter(xy, true) : allNotesOff(engine); }

/** live.thisdevice outlet 1: device on/off. Turning off closes every sounding note. */
function active(on) {
    ui.active = !!on;
    if (!ui.active) dispatch(panic());
    ui.dirty = true;
}

function notifydeleted() { dispatch(panic()); }

// ================================================================== MIDI in -> core -> out

function byte(b) {
    var msg = parser.feed(b);
    if (!msg) return;
    ui.inAt = now();
    logMonitor("IN ", msg);
    if (!ui.active) return;
    var routed = isXY() ? xyInput(xy, msg, ui.inAt) : routeInput(engine, msg);
    if (routed.quad >= 0) ui.quadInAt[routed.quad] = ui.inAt;
    if (routed.out.length) dispatch(routed.out);
    if (isXY()) { if (xy.busy && xyTask) xyTask.repeat(); }
    else if (!isEmpty(engine.smooth) && smoothTask) smoothTask.repeat();
}

/** Sends core messages: DIRECT = the track's MIDI To (Live puts everything on its one channel); SPLIT = the helper
 *  for each Rytm channel, plus the track's own output for recording unless that output is the Rytm itself. */
function dispatch(out) {
    var split = preset.global.outputMode === "split", ownOut = !split || !midiToIsDevice(), t = now();
    for (var i = 0; i < out.length; i++) {
        var m = out[i];
        if (ownOut) outlet(0, ["midi"].concat(m.bytes));
        if (split) {
            outlet(0, ["split", m.ch].concat(m.bytes));
            if (!helperAlive(m.ch)) ui.unrouted[m.ch] = t;
        }
        if (m.dest) meterFor(m);
        if (m.axis) ui.axisAt[m.axis] = t;
        else if (m.note !== undefined) ui.noteAt = t;
        logMonitor("OUT", m.bytes);
    }
    if (out.length) { ui.outAt = t; ui.dirty = true; }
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

/** Pushes the preset's parameter-backed fields to the Live parameters (preset import / autosave restore / device
 *  switch). The SYNTRX has no instruments: the Pad parameters keep the other device's values while it plays. */
function pushAllParams() {
    if (isXY()) return;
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
    var m, before = JSON.stringify([preset.quadrants, engine.macros]), pads = !isXY(), chromatic = pads && targetOf(preset).chromatic;
    if ((m = /^inst(\d)$/.exec(name))) {
        if (pads) assignInstrument(engine, +m[1], clamp(Math.round(value), 0, 11));
    } else if ((m = /^trig(\d)$/.exec(name))) {
        if (chromatic) preset.quadrants[+m[1]].triggerMode = value >= 0.5 ? "chromatic" : "normal";
    } else if ((m = /^note(\d)$/.exec(name))) {
        if (!chromatic) return;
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
    if (JSON.stringify([preset.quadrants, engine.macros]) !== before) { changed(false); xyKick(); }
}

// ================================================================== devices and persistence

/** The playing preset was edited or replaced: the bank and the engine of the active device follow. */
function setPreset(p) {
    preset = p;
    bank[device] = p;
    if (isXY()) xy.preset = p; else engine.preset = p;
}

/** Makes bank[dev] the playing preset. The caller has already ended what the previous device was playing. */
function install(dev) {
    device = dev;
    preset = bank[dev];
    dispatch(isXY() ? xyLoadPreset(xy, preset) : loadPreset(engine, preset));
}

/** Header tabs / editor: the device the pad plays. Notes end and the SYNTRX joystick recentres; nothing is erased. */
function selectDevice(dev) {
    if (DEVICES.indexOf(dev) < 0 || dev === device) return;
    dispatch(panic());
    install(dev);
    ui.overlay = null;
    ui.meters = [0, 0, 0, 0];
    if (ui.ready) pushAllParams();
    if (pad.fromPad) padFollow();
    say(DEVICE_LABELS[dev] + " · " + preset.name, false);
    changed(true);
}

function session() { return { format: SESSION_FORMAT, version: 1, device: device, presets: bank }; }

/** Live stores every device's preset with the set (hidden blob parameter). */
function getvalueof() { return JSON.stringify(session()); }

function setvalueof(text) {
    var raw;
    try { raw = JSON.parse(String(text)); } catch (e) { return; }
    if (adoptStored(raw)) ui.restored = true;
}

/** A session (every device's preset), or a single preset as sets and autosaves before the SYNTRX tab stored it. */
function adoptStored(raw) {
    if (!raw || raw.format !== SESSION_FORMAT) return adoptPreset(raw, false);
    var presets = raw.presets || {}, fixed = 0;
    for (var i = 0; i < DEVICES.length; i++) {
        var d = DEVICES[i], res = presets[d] ? validateAnyPreset(presets[d]) : null;
        if (res && res.ok && (res.preset.target || "rytm") === d) { bank[d] = res.preset; fixed += res.errors.length; }
    }
    dispatch(panic());
    install(DEVICES.indexOf(raw.device) >= 0 ? raw.device : "rytm");
    if (fixed) say("Loaded with " + fixed + " fixed field(s)", true);
    if (ui.ready) pushAllParams();
    changed(true);
    return true;
}

/** Validates a preset of any device, stores it in that device's place and switches to it; held notes are closed.
 *  Returns true when it was accepted. */
function adoptPreset(raw, pushParams) {
    var res = validateAnyPreset(raw);
    if (!res.ok) { say(res.errors[0], true); return false; }
    dispatch(panic());
    bank[res.preset.target || "rytm"] = res.preset;
    install(res.preset.target || "rytm");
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
    if (path && writeText(path, JSON.stringify(session(), null, 1))) ui.saved = true;
}

function restoreAutosave() {
    var path = autosavePath(), text = path ? readText(path) : null;
    if (!text) return;
    try { if (adoptStored(JSON.parse(text))) say("Restored last session", false); } catch (e) { say("Last session file unreadable", true); }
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
    outlet(0, "editor", JSON.stringify({ preset: preset, device: device, slot: ui.editSlot, monitor: ui.monitor,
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
    if (path === "@reset") {
        adoptPreset(isXY() ? syntrxFactory(0) : defaultPreset(device), true);
        say("Reset to default", false);
        return;
    }
    if (path === "@factory") { if (adoptPreset(syntrxFactory(value), true)) say("Factory " + preset.name, false); return; }
    if (path === "@device") { selectDevice(String(value)); return; }
    if (path === "@recenter") { recenter(); return; }
    if (path === "@export") { outlet(0, "savedialog"); return; }
    if (path === "@import") { outlet(0, "opendialog"); return; }
    if (path.indexOf("@pad.") === 0) { padCommand(path.substring(5), value); return; }
    var res = applyEdit(preset, path, value, validateAnyPreset);
    if (!res.ok) { say(res.errors[0] || "Edit refused", true); sendEditor(); return; }
    // a new joystick CC / channel / centre: the old CCs go back to the centre first, so nothing stays deflected
    if (isXY() && xyOutputChanged(preset, res.preset)) dispatch(xyRecenter(xy, false));
    // swapped in place: held notes keep sounding and still end on the note they started (the engines' active maps)
    setPreset(res.preset);
    if (/^quadrants\.\d\.(instrument|triggerMode|chromaticNote)$/.test(path)) pushAllParams();
    changed(true);
    xyKick();
}

/** RESET on the joystick panel: every slot lets go and both axes return to the centre; notes keep sounding. */
function recenter() {
    if (!isXY()) return;
    dispatch(xyRecenter(xy, false));
    say("Joystick centred", false);
}

// ================================================================== routing status (avobop_route.js, [midiinfo])

function midito(name, chName) { ui.midiTo = String(name); ui.midiToCh = chName === undefined ? null : String(chName); ui.dirty = true; }
function midifrom(name) { ui.midiFrom = String(name); ui.dirty = true; }

function inports(cmd, name) {
    if (cmd === "clear") ui.scan = [];
    else if (cmd === "append" && ui.scan) ui.scan.push(String(name));
    else if (cmd === "done" && ui.scan) { ui.inPorts = ui.scan; ui.scan = null; ui.dirty = true; }
}

/** Is the track's MIDI To the active device itself? (SPLIT mutes this track's own output then: the helpers send.)
 *  The SYNTRX has no USB port: it hangs on a USB-MIDI cable (here a DOREMiDi), so the cable's name counts. */
function midiToIsDevice() {
    var to = ui.midiTo || "";
    return isXY() ? /syntrx|doremidi/i.test(to) : /rytm/i.test(to);
}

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
    var res = validateAnyPreset(draft);
    if (!res.ok || res.errors.length) { say("BopPad preset not usable: " + (res.errors[0] || "invalid"), true); return; }
    setPreset(res.preset);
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
        if (midiToIsDevice()) return { warn: true, text: "SPLIT: this track's MIDI To muted (use Out helpers)" };
        return { warn: false, text: "SPLIT · Out ch " + (helperList().join(",") || "none yet") };
    }
    if (ui.midiTo === null) return { warn: false, text: "DIRECT · MIDI To ?" };
    var chNum = ui.midiToCh ? parseInt(String(ui.midiToCh).replace(/\D+/g, ""), 10) : NaN;
    if (isXY()) {   // Live re-channels the track's output: MIDI To's channel is the one the SYNTRX hears
        if (/rytm/i.test(ui.midiTo)) return { warn: true, text: "DIRECT · MIDI To: " + ui.midiTo + " (set the SYNTRX cable)" };
        if (!isNaN(chNum) && chNum !== g.channel) return { warn: true, text: "DIRECT · MIDI To ch " + chNum + " ≠ SYNTRX ch " + g.channel };
        return { warn: false, text: "DIRECT · " + ui.midiTo + " · CC " + g.ccX + " / " + g.ccY };
    }
    if (device === "dthing") return { warn: false, text: "DIRECT · MIDI To: " + ui.midiTo + " (D-Thing device track)" };
    if (!midiToIsDevice()) return { warn: true, text: "DIRECT · MIDI To: " + ui.midiTo + " (set Rytm)" };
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
    else if (isXY()) { drawJoystick(); drawMods(); }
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
    segment(TAB_X, 4, TAB_W, 14, ["RYTM", "SYNTRX II", "D-THING"], DEVICES.indexOf(device), "device");
    if (ui.overlay === "note") return;
    text("PAD " + quad().id + " MODS", MOD_X, 16, 8, C.dim, true, 0);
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
        var name = quadName(preset, q), muted = isXY() && !quadQ.noteOn;
        text(quadQ.id, lx, ly - 5, 8, sel ? C.white : qc, true, 1);
        text(name, lx, ly + 8, name.length > 3 ? 10 : 12, muted ? C.dim : (sel || glow > 0.3 ? C.white : C.label), true, 1);
        if (!isXY() && quadQ.triggerMode === "chromatic") text(noteName(quadQ.chromaticNote), lx, ly + 17, 7, sel ? C.white : qc, true, 1);
        if (isXY()) text(quadAxes(quadQ), lx, ly + 17, 7, sel ? C.white : qc, true, 1);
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

/** The axes a SYNTRX quadrant's enabled slots move, e.g. "X·Y". */
function quadAxes(qd) {
    var x = false, y = false;
    for (var s = 0; s < SLOTS; s++) {
        var m = qd.mods[s];
        if (!m.enabled) continue;
        if (m.axis !== "y") x = true;
        if (m.axis !== "x") y = true;
    }
    return (x ? "X" : "") + (x && y ? "·" : "") + (y ? "Y" : "");
}

/** Rytm instruments (12) or D-Thing steps (8): click assigns to the edited quadrant. */
function drawGrid() {
    var assigned = quad().instrument, names = targetOf(preset).instruments;
    for (var i = 0; i < names.length; i++) {
        var col = i % 4, row = Math.floor(i / 4);
        var x = GRID_X + col * (CELL_W + CELL_GAP), y = GRID_Y + row * (CELL_H + CELL_VGAP);
        keycap(x, y, CELL_W, CELL_H, names[i], assigned === i, names[i].length > 3 ? 9 : 11);
        var tags = quadsOn(i);
        for (var k = tags.length - 1, tx = x + CELL_W - 3; k >= 0; k--) {
            var tq = QUADRANTS.indexOf(tags.charAt(k));
            tx -= text(tags.charAt(k), tx, y + 8, 7, assigned === i ? C.white : PAD_QUAD_COLORS[tq], true, 2) + 1;
        }
        if (device === "rytm" && preset.global.trackChannels[i] === 0) text("OFF", x + 3, y + 8, 7, C.amber, true, 0);
        hit("inst", x, y, CELL_W, CELL_H, i);
    }
}

/** Under the instruments: the edited quadrant's trigger mode and note, its input channel and its trigger channel. */
function drawStrip() {
    var qd = quad(), x = GRID_X, y = STRIP_Y, chromatic = qd.triggerMode === "chromatic", tgt = triggerTarget(preset, preset.selected);
    rect(x, y, STRIP_W, 27, C.recess, 3);
    text("PAD " + qd.id + " › " + quadName(preset, preset.selected), x + 6, y + 10, 8, C.white, true, 0);
    var info = "in ch " + qd.channel + (qd.note >= 0 ? " · note " + qd.note : "") + "  ·  " + (tgt.ch > 0 ? "trig ch " + tgt.ch : "trig ch OFF");
    text(info, x + STRIP_W - 6, y + 10, 7, tgt.ch > 0 ? C.dim : C.amber, true, 2);
    hit("inch", x + 110, y, STRIP_W - 110, 12, 0);
    if (targetOf(preset).chromatic) segment(x + 4, y + 13, 96, 12, ["NORMAL", "CHROM"], chromatic ? 1 : 0, "trigmode");
    else text("STEP NOTE", x + 8, y + 22, 7, C.dim, true, 0);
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
        var summary, warn = false, level = ui.meters[s];
        if (isXY()) {
            summary = xySlotSummary(preset, q, s);
            level = xySlotLevel(xy, q, s);
        } else {
            summary = slotSummary(preset, q, s);
            var dest = slot.dest ? resolveDest(preset, q, slot) : null;
            warn = dest && dest.ch < 1;
            if (warn) summary += "  (ch OFF)";
        }
        text(fit(summary, 10, false, 200), MOD_X + 66, y + 15, 10, warn ? C.amber : (on ? C.label : C.dim), false, 0);
        hit("modedit", MOD_X + 22, y, 246, MOD_H, s);
        rect(MOD_X + 272, y + 8, 34, 6, C.well, 2);
        if (on) rect(MOD_X + 272, y + 8, Math.max(1, 34 * level), 6, C.accent, 2);
        text(Math.round(macro.depth * 100) + "%", MOD_X + MOD_W - 6, y + 15, 9, macro.on ? C.label : C.faint, true, 2);
        hit("moddepth", MOD_X + 308, y, 38, MOD_H, s);
    }
}

/** A small value box: label above-left inside, value right; wheel / click handled by its hit id. */
function chip(x, y, w, label, value, id, lit) {
    rect(x, y, w, 13, lit ? C.accent : C.well, 2);
    text(label, x + 3, y + 9, 6, lit ? C.white : C.dim, true, 0);
    text(value, x + w - 3, y + 10, 8, C.white, true, 2);
    hit(id, x, y, w, 13, 0);
}

/** The SYNTRX joystick seen from above: live X / Y, the quadrants that move it on the rim, CC and mix settings. */
function drawJoystick() {
    var t = now(), g2 = preset.global, ax = xy.axes, act = xyQuadActivity(xy);
    rect(GRID_X, 24, STRIP_W, 104, C.recess, 3);
    rect(JOY_CX - JOY_R - 3, JOY_CY - JOY_R - 3, 2 * JOY_R + 6, 2 * JOY_R + 6, C.well, 2 * JOY_R + 6);
    for (var q = 0; q < 4; q++) {   // rim arcs at the quadrants' physical places, lit while they move the stick
        var qc = PAD_QUAD_COLORS[q];
        color(act[q] ? qc : [qc[0], qc[1], qc[2], 0.18]);
        g.set_line_width(act[q] ? 4 : 2);
        g.arc(JOY_CX, JOY_CY, JOY_R + 1, QUAD_ANGLES[q] + 0.08, QUAD_ANGLES[q] + Math.PI / 2 - 0.08);
        g.stroke();
    }
    color(C.faint);              // crosshair and the centre ring
    g.set_line_width(1);
    g.move_to(JOY_CX - JOY_R + 4, JOY_CY); g.line_to(JOY_CX + JOY_R - 4, JOY_CY);
    g.move_to(JOY_CX, JOY_CY - JOY_R + 4); g.line_to(JOY_CX, JOY_CY + JOY_R - 4);
    g.stroke();
    var cr = JOY_R * Math.abs(g2.center - 64) / 64;
    if (cr > 1) { g.arc(JOY_CX, JOY_CY, cr, 0, 2 * Math.PI); g.stroke(); }
    var px = JOY_CX + (ax.x.y - 64) / 64 * (JOY_R - 6), py = JOY_CY - (ax.y.y - 64) / 64 * (JOY_R - 6);
    color([C.accent[0], C.accent[1], C.accent[2], 0.45]);   // the rod from the pivot to the cap
    g.set_line_width(3);
    g.move_to(JOY_CX, JOY_CY); g.line_to(px, py);
    g.stroke();
    rect(JOY_CX - 3, JOY_CY - 3, 6, 6, C.dim, 6);
    rect(px - 7, py - 7, 14, 14, C.ebony, 14);
    strokeRect(px - 7, py - 7, 14, 14, C.white, 14, 1.5);
    rect(px - 3, py - 3, 6, 6, xy.busy ? C.accent : C.label, 6);
    hit("joy", JOY_CX - JOY_R, JOY_CY - JOY_R, 2 * JOY_R, 2 * JOY_R, 0);
    var x0 = JOY_COL, cw = 50;
    led(x0 + 4, 32, t - ui.axisAt.x < LED_MS, C.accent);
    text("X " + (ax.x.sent === null ? "–" : ax.x.sent), x0 + 11, 36, 11, C.white, true, 0);
    led(x0 + cw + 6, 32, t - ui.axisAt.y < LED_MS, C.accent);
    text("Y " + (ax.y.sent === null ? "–" : ax.y.sent), x0 + cw + 13, 36, 11, C.white, true, 0);
    chip(x0, 43, cw - 2, "CC X", String(g2.ccX), "ccx");
    chip(x0 + cw, 43, cw - 2, "CC Y", String(g2.ccY), "ccy");
    chip(x0, 59, cw - 2, "MIX X", XY_POLICY_LABELS[g2.policyX], "polx");
    chip(x0 + cw, 59, cw - 2, "MIX Y", XY_POLICY_LABELS[g2.policyY], "poly");
    chip(x0, 75, cw - 2, "SMOOTH", g2.smooth + "ms", "xysmooth");
    chip(x0 + cw, 75, cw - 2, "ENV", "×" + g2.envScale.toFixed(2).replace(/0$/, ""), "xyenv");
    led(x0 + 4, 97, t - ui.noteAt < LED_MS, C.accent);
    text("NOTE ch " + g2.channel, x0 + 11, 100, 7, C.dim, true, 0);
    keycap(x0, 106, 2 * cw - 2, 17, "RESET CENTRE", false, 8);
    hit("recenter", x0, 106, 2 * cw - 2, 17, 0);
}

function drawNoteOverlay() {
    if (isXY()) return drawXYNoteOverlay();
    var q = preset.selected, qd = quad(), x = GRID_X, w = VW - GRID_X - EDGE_X;
    var chromatic = qd.triggerMode === "chromatic", note = chromatic ? qd.chromaticNote : normalNote(preset, qd);
    rect(x, 24, w, 104, C.recess, 3);
    strokeRect(x, 24, w, 104, C.edge, 3, 1);
    text("PAD " + qd.id + " › " + quadName(preset, q) + " · TRIGGER NOTE", x + 10, 38, 9, C.white, true, 0);
    if (targetOf(preset).chromatic) segment(x + 190, 28, 150, 14, ["NORMAL", "CHROMATIC"], chromatic ? 1 : 0, "trigmode");
    if (!chromatic) {
        var auto = qd.triggerNote === AUTO_NOTE;
        rect(x + 350, 28, 70, 14, auto ? C.accent : C.well, 1);
        text(device === "dthing" ? "STEP NOTE" : "TRACK NOTE", x + 385, 38, 7, auto ? C.white : C.dim, true, 1);
        hit("noteauto", x + 350, 28, 70, 14, 0);
    }
    text("DONE", x + w - 10, 38, 9, C.accent, true, 2);
    hit("noteclose", x + w - 50, 26, 46, 16, 0);
    var rx = drawKeyboard(x, chromatic ? CHROMATIC_LO : 0, chromatic ? CHROMATIC_HI : 127, note), ky = 50, tgt = triggerTarget(preset, q);
    text(noteName(note), rx, ky + 24, 22, chromatic ? C.accent : C.white, true, 0);
    text("MIDI " + note, rx, ky + 40, 10, C.label, true, 0);
    text((tgt.ch > 0 ? "ch " + tgt.ch : "ch OFF") + (chromatic ? " · plays the Rytm's ACTIVE track" : " · track trigger"),
        rx, ky + 54, 8, chromatic ? C.amber : C.dim, false, 0);
    text(chromatic ? "Notes 12–59 (C1–B4), manual 8.6. Chromatic play must be on in the Sound." :
        "TRACK NOTE = the instrument's own note (BD 0 … CB 11, manual C.8).", x + 10, 122, 8, C.dim, false, 0);
}

/** SYNTRX quadrant: its note, NOTE ON/OFF and the channel it plays on. */
function drawXYNoteOverlay() {
    var qd = quad(), x = GRID_X, w = VW - GRID_X - EDGE_X, ky = 50, ch = qd.outChannel > 0 ? qd.outChannel : preset.global.channel;
    rect(x, 24, w, 104, C.recess, 3);
    strokeRect(x, 24, w, 104, C.edge, 3, 1);
    text("PAD " + qd.id + " › SYNTRX II · NOTE", x + 10, 38, 9, C.white, true, 0);
    segment(x + 190, 28, 110, 14, ["NOTE ON", "NOTE OFF"], qd.noteOn ? 0 : 1, "noteon");
    rect(x + 310, 28, 90, 14, C.well, 1);
    text("OUT CH " + (qd.outChannel > 0 ? qd.outChannel : "= " + preset.global.channel), x + 355, 38, 7, C.label, true, 1);
    hit("outch", x + 310, 28, 90, 14, 0);
    text("DONE", x + w - 10, 38, 9, C.accent, true, 2);
    hit("noteclose", x + w - 50, 26, 46, 16, 0);
    var rx = drawKeyboard(x, 0, 127, qd.outNote);
    text(noteName(qd.outNote), rx, ky + 24, 22, qd.noteOn ? C.white : C.dim, true, 0);
    text("MIDI " + qd.outNote, rx, ky + 40, 10, C.label, true, 0);
    text(qd.noteOn ? "ch " + ch + " · velocity = response curve" : "no note: this pad only moves the joystick", rx, ky + 54, 8,
        qd.noteOn ? C.dim : C.amber, false, 0);
    text("Notes below the SYNTRX's Note Offset are ignored by the synth. Wheel on OUT CH: 0 = the SYNTRX channel.",
        x + 10, 122, 8, C.dim, false, 0);
}

/** One octave of keys with octave arrows; notes outside lo..hi are greyed. Returns the x where the readout goes. */
function drawKeyboard(x, lo, hi, note) {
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
    return ex + 44;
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

/** The quadrant the UI edits, on the playing preset (the SYNTRX's is not engine.preset, so not core's selectQuadrant). */
function selectForEdit(q) {
    if (!isNum(q) || q < 0 || q > 3 || preset.selected === q) return;
    preset.selected = q;
    ui.meters = [0, 0, 0, 0];
    changed(true);
}

/** Right-click arrives as ctrl (macOS) or as button 2; cmd-click is the fallback when Live keeps the right click. */
function onclick(x, y, button, cmd, shift, capslock, option, ctrl) {
    var h = findHit(x, y);
    if (!h) return;
    var secondary = ctrl || cmd || button === 2, q = preset.selected, qd = quad();
    if (h.id === "quad") {
        selectForEdit(h.arg);
        if (secondary) openNotes();
    } else if (h.id === "device") {
        selectDevice(DEVICES[h.arg]);
    } else if (h.id === "recenter") {
        recenter();
    } else if (h.id === "polx" || h.id === "poly") {
        var key = h.id === "polx" ? "policyX" : "policyY", pi = XY_POLICIES.indexOf(preset.global[key]);
        edit("global." + key, JSON.stringify(XY_POLICIES[(pi + (shift ? XY_POLICIES.length - 1 : 1)) % XY_POLICIES.length]));
    } else if (h.id === "noteon") {
        edit("quadrants." + q + ".noteOn", JSON.stringify(h.arg === 0));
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
    } else if (h.id === "outmode" || h.id === "export" || /^(ccx|ccy|xysmooth|xyenv|outch)$/.test(h.id)) {
        openEditor(-1);   // the joystick chips change with the wheel; a click opens their page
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
    else if (h.id === "inst") outlet(0, "setparam", "inst" + q, clamp(quad().instrument - step, 0, targetOf(preset).instruments.length - 1));
    else if (h.id === "quad") selectForEdit(clamp(q - step, 0, 3));
    else if (h.id === "inch") edit("quadrants." + q + ".channel", JSON.stringify(clamp(quad().channel + step, 1, 16)));
    else if (h.id === "outch") edit("quadrants." + q + ".outChannel", JSON.stringify(clamp(quad().outChannel + step, 0, 16)));
    else if (h.id === "ccx" || h.id === "ccy") wheelCC(h.id === "ccx" ? "ccX" : "ccY", step);
    else if (h.id === "xysmooth") edit("global.smooth", JSON.stringify(clamp(preset.global.smooth + 10 * step, 0, 2000)));
    else if (h.id === "xyenv") edit("global.envScale", JSON.stringify(clamp(preset.global.envScale + 0.25 * step, 0.25, 4)));
}

/** Wheel on CC X / CC Y: the next free CC (the two must differ). */
function wheelCC(key, step) {
    var other = preset.global[key === "ccX" ? "ccY" : "ccX"], v = preset.global[key] + step;
    if (v === other) v += step;
    if (v >= 0 && v <= 119) edit("global." + key, JSON.stringify(v));
}

/** The note the edited quadrant plays: SYNTRX note, chromatic note, or normal trigger note. */
function currentNote(qd) {
    if (isXY()) return qd.outNote;
    return qd.triggerMode === "chromatic" ? qd.chromaticNote : normalNote(preset, qd);
}

function openNotes() {
    ui.overlay = "note";
    ui.octave = Math.floor(currentNote(quad()) / 12);
    ui.dirty = true;
}

function stepNote(step) { setNote(currentNote(quad()) + step); }

function setNote(n) {
    var q = preset.selected, qd = quad();
    if (isXY()) edit("quadrants." + q + ".outNote", JSON.stringify(clamp(n, 0, 127)));
    else if (qd.triggerMode === "chromatic") outlet(0, "setparam", "note" + q, clamp(n, CHROMATIC_LO, CHROMATIC_HI));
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
