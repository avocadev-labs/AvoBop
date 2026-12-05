// Unit checks of m4l/js/boppad.js against bytes the BopPad Editor 1.1.1 itself produces (docs/BOPPAD_PROTOCOL.md).
var fs = require("fs");
var path = require("path");
var pad = require("../m4l/js/boppad.js");
var core = require("../m4l/js/core.js");
var check = require("./check.js");

function hex(bytes) { return bytes.map(function (b) { return (b < 16 ? "0" : "") + b.toString(16).toUpperCase(); }).join(" "); }

// the editor's template, field by field (shared/fixtures/boppad_template.tsv: index, name, value with preset_num 1)
var tsv = fs.readFileSync(path.join(__dirname, "..", "shared", "fixtures", "boppad_template.tsv"), "utf8").trim().split("\n");
// name characters are "" in the editor's template; its encoder sends them as charCode 0
var expected = tsv.map(function (line) { var v = line.split("\t")[2]; return v === "\"\"" ? 0 : Number(v); });
check.eq(pad.padTemplate(1), expected, "padTemplate matches the editor's template");

// full preset message: the editor's default template sent to slot 1
var msg = pad.padPresetMessage(pad.padTemplate(1), 1);
check.eq(msg.length, 531, "preset message is 531 bytes");
check.eq(hex(msg.slice(0, 26)), "F0 00 01 5F 7A 75 00 01 22 20 21 01 40 01 03 00 00 05 10 7F 7F 32 7F 01 7F 56",
    "preset message head");
check.eq(hex(msg.slice(-2)), "08 F7", "preset message tail");
var payload = pad.padUnpack(msg.slice(10, msg.length - 1));
check.eq(payload[3 + 448], 0xFA, "checksum of the template in slot 1");

// live edit: quadrant B note 1 (field 146) = 36
check.eq(pad.padNoteField(1, 0), 146, "B note 1 is field 146");
check.eq(hex(pad.padEditMessage(146, 36)), "F0 00 01 5F 7A 75 00 01 22 21 21 01 00 12 24 00 00 09 F7", "live edit bytes");

// pack/unpack round trip incl. negative int8 and partial groups
var bytes = [0xA1, 0x7F, 0x80, 0xFF, 1, 2, 3, 4, 200];
check.eq(pad.padUnpack(pad.padPack(bytes)).slice(0, bytes.length), bytes, "pack/unpack round trip");

// a dump as the pad sends it: F0, packed [count hi, count lo, 448 fields, checksum], F7 — 522 bytes
function dump(fields) {
    var raw = [1, 0xC0].concat(fields.map(function (v) { return v & 0xFF; }), [0]);
    return [0xF0].concat(pad.padPack(raw), [0xF7]);
}
var f = pad.padTemplate(3);
f[pad.padQuadField(0, "gain")] = 175;           // uint8 > 127 must not come back negative
f[pad.padModField(2, 1, "type")] = pad.PAD_TYPE.chanpressure;
var d = dump(f);
check.eq(d.length, 522, "dump length");
check.eq(pad.padParseDump(d), { slot: 3, fields: f }, "dump parses back to the same fields");
check.eq(pad.padParseDump(d.slice(1)), null, "wrong length is not a dump");

// editor controls -> raw fields
var t = pad.padTemplate(0);
check.eq(pad.padChanges(t, "sensitivity", 1, 0, 7), [[120, 12], [121, 7], [124, 14]], "sensitivity writes on/off/delta amp");
check.eq(pad.padChanges(t, "modGain", 0, 2, 150), [[pad.padModField(0, 2, "gainMsb"), 0], [pad.padModField(0, 2, "gainLsb"), 150]],
    "modline gain is two bytes");
var inv = pad.padApply(t, pad.padChanges(t, "modSource", 0, 1, "radius"));
inv = pad.padApply(inv, pad.padChanges(inv, "modInvert", 0, 1, true));
check.eq(pad.padModSource(inv, 0, 1), { source: "radius", invert: true }, "invert adds one to the source code");
check.eq(pad.padSensitivity(pad.padApply(t, pad.padChanges(t, "sensitivity", 0, 0, 3)), 0), 3, "sensitivity reads back");
check.eq(pad.padChanges(t, "modType", 0, 0, "cc"), [], "modline 1 stays the note line");
check.eq(pad.padName(pad.padApply(t, pad.padChanges(t, "name", 0, 0, "Hello Rytm, too long name"))), "Hello Rytm, too ",
    "name is 16 ASCII characters");

// AVO BOP input profile -> pad -> back
var preset = core.defaultPreset();
preset.global.input.radius = { type: "polypressure", cc: 0 };
preset.global.input.relativeRadius = { type: "none", cc: 0 };
preset.quadrants[3].channel = 9;
var matched = pad.padFromInput(pad.padTemplate(0), preset);
var back = pad.padToInput(matched);
check.eq(back.input, { pressure: { type: "cc", cc: 20 }, radius: { type: "polypressure", cc: 0 },
    initialRadius: { type: "cc", cc: 22 }, relativeRadius: { type: "none", cc: 0 } }, "input profile survives the pad");
check.eq(back.channels, [1, 2, 3, 9], "quadrant channels survive the pad");
check.eq(pad.padModSource(matched, 2, 0), { source: "velocity", invert: false }, "modline 1 plays with velocity");
check.eq(matched[pad.padNoteField(1, 0)], 49, "a quadrant without a note gets C3+q");
var shared = pad.padApply(matched, pad.padChanges(matched, "channel", 1, 0, 1));
check.eq(pad.padToInput(shared).notes, [48, 49, -1, -1], "quadrants sharing a channel get a note filter");
check.eq(pad.padDiff(matched, shared), [[pad.padQuadField(1, "channel"), 0]], "diff lists the changed field");

check.summary("boppad");
