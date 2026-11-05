# AVO BOP Link — the BopPad conversation

AVO BOP reads and writes the BopPad's presets the way the Keith McMillen BopPad Editor does (format:
`docs/BOPPAD_PROTOCOL.md`, code: `m4l/js/boppad.js`). Live filters SysEx on its MIDI ports, so a small helper,
**AVO BOP Link** (`link/main.swift`), opens the BopPad's CoreMIDI ports itself and relays SysEx to the device over
OSC on localhost. Notes and CCs still reach AVO BOP through the track (MIDI From = BopPad), as before.

```
BopPad ──USB── CoreMIDI ──┬── Live track (notes, CCs) ──> AVO BOP [midiin]
                          └── AVO BOP Link (SysEx) <──OSC 47480/47481──> AVO BOP [udpsend]/[udpreceive]
```

## Messages (OSC over UDP, 127.0.0.1)

| Direction | Port | Address | Arguments |
|---|---|---|---|
| device → link | 47480 | `/sysex` | int bytes: a fragment of one F0 … F7 message |
| device → link | 47480 | `/hello` | — (asks for a status now) |
| link → device | 47481 | `/status` | int 1/0 (BopPad ports found), string port name — every second |
| link → device | 47481 | `/sysex` | int bytes: a fragment of a SysEx message from the BopPad |

SysEx travels in fragments of at most 120 bytes so every datagram stays far below Max's UDP packet limits; a message
starts at F0 and is complete at F7. The link sends every SysEx from the BopPad's port (its replies carry no maker ID).
Only one AVO BOP instance can receive on 47481; a second one shows NO LINK.

## What the device does with it (`m4l/js/panel.js`, BopPad link section)

- **Link appears** → reads the pad: the request answers with five dumps, the edit buffer first, then slots 1–4.
- **FOLLOW PAD** (default on) → whenever the edit buffer changes (a dump, or an edit on the BOPPAD page), AVO BOP's
  input profile and quadrant channels are rewritten from the pad's modlines (`padToInput`): the INPUT page always
  matches what the pad sends. Quadrants sharing a channel get their first note as note filter.
- **BOPPAD page edits** go to the pad at once as single-field edits (`01 22 21`, the editor's live edit); ALL
  QUADRANTS repeats them for A–D, like the editor's All Quadrant Mode.
- **LOAD n** puts stored slot n into the edit buffer (`01 22 20` with preset_num 0: heard at once, not stored).
- **SEND TO BOPPAD** stores the edit buffer in the destination slot (`01 22 20` with preset_num = slot).
- **MATCH PAD TO AVO** writes AVO BOP's input profile into the pad (`padFromInput`): each quadrant on AVO BOP's
  channel, modline 1 = note with velocity, modlines 2–5 = pressure / radius / initial radius / relative radius as the
  INPUT page expects them. Modline 6, sensitivity, gain, density and the name stay.

Program/bank changes are still dropped on input (`docs/DECISIONS.md` D4); the BOPPAD page can set them on the pad.

## Install and run

| Task | Command |
|---|---|
| Build link + simulated pad | `sh link/build.sh` → `build/avobop-link`, `build/boppad-sim` |
| End-to-end test (no hardware) | `node link/tests/e2e.js` |
| Install as LaunchAgent (always on) | `sh scripts/install_link.sh` (`--remove` to uninstall) |
| Ask a running link (and the pad) | `python3 tools/link_probe.py [--read]` |

**The AVO BOP app is a link too** (`app/Sources/Link/DeviceLink.swift`): while it runs it binds 47480 and serves
the same messages from its own BopPad ports, so the device shows LINK without the helper. Whichever starts first
owns 47480; the other stays out of the way (the app then simply has no device link). Both the app and the device
play from the pad: with both running, pick one output for the Rytm, or every hit plays twice.

The LaunchAgent (`com.avobop.link`) runs `~/Library/Application Support/AVO BOP/avobop-link` and logs errors next
to it. The panel shows LINK / NO LINK next to the BopPad status; clicking it opens the BOPPAD page.

## CoreMIDI notes

- Input uses a MIDI 1.0 UMP port; SysEx arrives as sysex7 packets (status 0 complete, 1 start, 2 continue, 3 end).
- `MIDIEventPacket` can hold more than its 64-word tuple (a 531-byte SysEx sent to a destination arrives as 86-word
  packets): packets are read in place, never by copying the struct.
- `MIDISendSysex` advances `request.data` while sending: the completion frees the original buffer kept in
  `completionRefCon`.
