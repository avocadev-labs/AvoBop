// out_panel.js — face of AVO BOP Out, the SPLIT-mode helper: one per Rytm MIDI channel, each on its own MIDI track
// whose MIDI To is the Rytm on that channel. It forwards what AVO BOP addresses to its channel (the patcher does the
// routing); this panel shows the channel, the traffic and whether the track's MIDI To matches.
// Inputs: "channel <n>" (the Live parameter's echo), "sent" (a message left), "midito <name> <channel name>".
// Outlet 0: "setch <n>" -> the Channel parameter.
autowatch = 0;
inlets = 1;
outlets = 1;
mgraphics.init();
mgraphics.relative_coords = 0;
mgraphics.autofill = 0;

var OW = 150;
var OH = 169;
var LED_MS = 90;
var FRAME_MS = 50;
var C = {
    top: [0.135, 0.137, 0.145, 1], bottom: [0.075, 0.077, 0.082, 1], edge: [0.24, 0.245, 0.26, 1],
    recess: [0.052, 0.054, 0.058, 1], white: [0.94, 0.94, 0.95, 1], dim: [0.48, 0.50, 0.53, 1],
    green: [0.36, 0.92, 0.52, 1], amber: [1.0, 0.70, 0.22, 1], ledOff: [0.17, 0.18, 0.19, 1]
};
var state = { channel: 1, sentAt: -1e9, midiTo: null, midiToCh: null, drawnLit: false };
var g = mgraphics;

function now() { return new Date().getTime(); }

function bang() {
    var t = new Task(function () {
        var lit = now() - state.sentAt < LED_MS;
        if (lit || state.drawnLit) mgraphics.redraw();
    }, this);
    t.interval = FRAME_MS;
    t.repeat();
}

function channel(n) { state.channel = Math.max(1, Math.min(16, Math.round(n))); mgraphics.redraw(); }
function sent() { state.sentAt = now(); }
function midito(name, chName) { state.midiTo = String(name); state.midiToCh = chName === undefined ? "" : String(chName); mgraphics.redraw(); }

/** [ok, text] for the track's MIDI To against this helper's channel. */
function status() {
    if (state.midiTo === null) return [true, "MIDI To ?"];
    if (!/rytm/i.test(state.midiTo)) return [false, "MIDI To: set Rytm"];
    var ch = parseInt(String(state.midiToCh).replace(/\D+/g, ""), 10);
    if (!isNaN(ch) && ch !== state.channel) return [false, "MIDI To ch " + ch + " ≠ " + state.channel];
    return [true, "Rytm · ch " + state.channel];
}

function text(s, x, y, size, c, bold) {
    g.select_font_face(bold ? "Arial Bold" : "Arial");
    g.set_font_size(size);
    var w = g.text_measure(String(s))[0];
    g.set_source_rgba(c[0], c[1], c[2], c[3]);
    g.move_to(x - w / 2, y);
    g.show_text(String(s));
}

function paint() {
    var sx = box.rect[2] - box.rect[0], sy = box.rect[3] - box.rect[1];
    g.save();
    g.scale(sx / OW, sy / OH);
    var p = g.pattern_create_linear(0, 0, 0, OH);
    p.add_color_stop_rgba(0, C.top[0], C.top[1], C.top[2], 1);
    p.add_color_stop_rgba(1, C.bottom[0], C.bottom[1], C.bottom[2], 1);
    g.set_source(p);
    g.rectangle(0, 0, OW, OH);
    g.fill();
    text("AVO BOP OUT", OW / 2, 18, 11, C.white, true);
    g.set_source_rgba(C.recess[0], C.recess[1], C.recess[2], 1);
    g.rectangle_rounded(20, 30, OW - 40, 70, 4, 4);
    g.fill();
    text("CHANNEL", OW / 2, 44, 8, C.dim, true);
    text(state.channel, OW / 2, 86, 36, C.white, true);
    text("‹", 30, 74, 16, C.dim, true);
    text("›", OW - 30, 74, 16, C.dim, true);
    var lit = now() - state.sentAt < LED_MS, c = lit ? C.green : C.ledOff;
    state.drawnLit = lit;
    g.set_source_rgba(c[0], c[1], c[2], 1);
    g.ellipse(OW / 2 - 4, 108, 8, 8);
    g.fill();
    var st = status();
    text(st[1], OW / 2, 134, 9, st[0] ? C.dim : C.amber, true);
    text("one per Rytm channel", OW / 2, 156, 8, C.dim, false);
    g.restore();
}

function onclick(x, y) {
    var px = x * OW / (box.rect[2] - box.rect[0]);
    if (px < OW / 3) outlet(0, "setch", Math.max(1, state.channel - 1));
    else if (px > 2 * OW / 3) outlet(0, "setch", Math.min(16, state.channel + 1));
}

function onwheel(x, y, wx, wy) {
    if (wy) outlet(0, "setch", Math.max(1, Math.min(16, state.channel + (wy > 0 ? 1 : -1))));
}

if (typeof module !== "undefined") module.exports = { status: status, state: state };
