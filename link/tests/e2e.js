// End-to-end check of AVO BOP Link with a simulated BopPad (no hardware): build/boppad-sim publishes "BopPad Sim"
// CoreMIDI ports, build/avobop-link must find them, and this script talks OSC to the link exactly as the device does
// (fragments of 120 bytes). Usage: bash link/build.sh && node link/tests/e2e.js
"use strict";
const dgram = require("dgram");
const fs = require("fs");
const os = require("os");
const path = require("path");
const { spawn } = require("child_process");
const pad = require("../../m4l/js/boppad.js");
const check = require("../../tests/check.js");

const ROOT = path.join(__dirname, "..", "..");
const LINK_PORT = 47480, REPLY_PORT = 47481, FRAGMENT = 120;

function osc(address, ints) {
    const str = s => { const b = Buffer.from(s); return Buffer.concat([b, Buffer.alloc(4 - (b.length % 4))]); };
    const args = Buffer.alloc(4 * ints.length);
    ints.forEach((v, i) => args.writeInt32BE(v, 4 * i));
    return Buffer.concat([str(address), str("," + "i".repeat(ints.length)), args]);
}

/** Address + int/string arguments of one OSC message. */
function parse(buf) {
    let at = 0;
    const str = () => { const end = buf.indexOf(0, at); const s = buf.toString("utf8", at, end); at = (end + 4) & ~3; return s; };
    const address = str(), tags = str().slice(1), args = [];
    for (const t of tags) {
        if (t === "i") { args.push(buf.readInt32BE(at)); at += 4; } else if (t === "s") args.push(str());
    }
    return { address, args };
}

function dump(fields) { return [0xF0].concat(pad.padPack([1, 0xC0].concat(fields.map(v => v & 0xFF), [0])), [0xF7]); }

const dumpsFile = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "avobop-e2e-")), "dumps.txt");
const dumps = [0, 1, 2, 3, 4].map(s => dump(pad.padTemplate(s)));
fs.writeFileSync(dumpsFile, dumps.map(d => d.join(" ")).join("\n"));

const sim = spawn(path.join(ROOT, "build", "boppad-sim"), [dumpsFile]);
let simOut = "";
sim.stdout.on("data", d => { simOut += d; });
let link = null;
const sock = dgram.createSocket("udp4");
const statuses = [], messages = [];
let incoming = null;
sock.on("message", buf => {
    const m = parse(buf);
    if (m.address === "/status") statuses.push(m.args);
    if (m.address !== "/sysex") return;
    if (m.args[0] === 0xF0) incoming = [];
    if (!incoming) return;
    incoming = incoming.concat(m.args);
    if (m.args[m.args.length - 1] === 0xF7) { messages.push(incoming); incoming = null; }
});
const send = (address, ints) => sock.send(osc(address, ints), LINK_PORT, "127.0.0.1");
const sendSysex = bytes => { for (let i = 0; i < bytes.length; i += FRAGMENT) send("/sysex", bytes.slice(i, i + FRAGMENT)); };
const wait = ms => new Promise(r => setTimeout(r, ms));

sock.bind(REPLY_PORT, "127.0.0.1", async () => {
    await wait(500);
    link = spawn(path.join(ROOT, "build", "avobop-link"), [], { stdio: ["ignore", "inherit", "inherit"] });
    await wait(1500);
    send("/hello", []);
    await wait(500);
    const last = statuses[statuses.length - 1] || [];
    check.eq(last, [1, "BopPad Sim"], "the link finds the BopPad's ports and reports them");

    sendSysex(pad.padRequestPresets());
    await wait(1500);
    check.eq(messages.length, 5, "a read brings five dumps (edit buffer + slots 1-4)");
    check.eq(messages.map(m => (pad.padParseDump(m) || {}).slot), [0, 1, 2, 3, 4], "every dump arrives whole and parses");

    sendSysex(pad.padPresetMessage(pad.padTemplate(0), 2));
    sendSysex(pad.padEditMessage(146, 36));
    await wait(800);
    check.eq(simOut.trim().split("\n").filter(l => l.startsWith("got")), ["got 11", "got 531", "got 19"],
        "the request, a 531-byte preset write and a live edit reach the pad whole");

    link.kill();
    sim.kill();
    sock.close();
    check.summary("link e2e");
});
