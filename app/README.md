# AVO BOP app (macOS, SwiftUI)

A standalone BopPad performance controller for the Analog Rytm MKII and the D-Thing (Moog DFAM). Two tabs (D17)
under one top bar (kit selector, tempo, SAVE, ports): **PLAYING** (opens by default; the four quadrants as large tiles
laid out like the pad, sound name, flash on every strike, held pressure and ROLL on their own bar; click a tile to
play it) and **TRIGGER** (the round pad as it lies on the table: click a quadrant or turn on *Select on hit*; the
selected quadrant's live strike velocity, pressure and radius; SOUND = its trigger, auditioned on every change;
RESPONSE = its pressure roll threshold and hold time with TEST TAP / TEST HOLD; its mapping rows). The pad's stored
slots and the kit files are in TRIGGER › PAD & LIBRARY…. **EXPRESSION** is the lab (D19); **SOUND** (D20) listens
to an audio input (the Rytm's return) and shows per quadrant whether each strike came back as sound (SOUND / NO
SOUND), its latency and peak, a tally, and the last strikes. One row per mapping, in the play order C → D → A → B: the BopPad gesture with a live meter on the left, the device's track /
section / parameter, the exact MIDI message and channel on the right. A row glows in its quadrant's colour when its
message goes out (outlined only, value in parentheses, when no output is connected).

![AVO BOP](docs/screenshot.png)

## Commands

| Task | Command |
|---|---|
| Build `build/AVO BOP.app` (no install) | `sh app/build.sh` (`--debug` for -Onone) |
| Tests (fixtures, validation, BopPad SysEx, rows) | `sh app/test.sh` |
| Check against the real pad (headless) | `"build/AVO BOP.app/Contents/MacOS/AVO BOP" --probe` |
| Render the window to a PNG | `"build/AVO BOP.app/Contents/MacOS/AVO BOP" --snapshot app/docs/screenshot.png [playing\|trigger] [ar1…ar4\|dt1…dt3]` |
| Strikes + tab switches, headless (PNGs into a folder) | `"build/AVO BOP.app/Contents/MacOS/AVO BOP" --selftest <folder>` |
| Record an input headless (levels, sounds) | `"build/AVO BOP.app/Contents/MacOS/AVO BOP" --sound-probe [seconds] [device name part] [channel]` |
| Install | copy `build/AVO BOP.app` to `/Applications` (not done by any script) |

swiftc + the Command Line Tools SDK (SwiftPM is broken on this machine); `app/sdk.sh` picks MacOSX26.5.sdk first
because the 27 SDK's SwiftUI macros need Xcode. Warnings are errors.

## How it works

- **Engine** = a line-by-line Swift port of `m4l/js/core.js` (`Engine/`), checked against every case of
  `shared/fixtures/mapping.json`. Presets are the same v3 `*.avobop.json` files the Max device uses, read from and
  saved to `~/Documents/AVO BOP/Presets` (`Model/`).
- **Rows** (`Mapping/`) are a view of the preset: each quadrant has a trigger row (hit → track trig) and one row per
  enabled modulation slot (4 per quadrant). A modulation row aimed at another track than its quadrant's uses the
  slot's channel override (`mods[i].channel` = that track's channel).
- **MIDI** (`MIDI/`): listens to the port named *BopPad* and sends to the active preset's output: its saved
  `destination`, else automatic for its device (Rytm: a port containing *Rytm*; D-Thing: *Companion In (D-Thing)*,
  the D-Thing Companion standalone's virtual input, then a *D-Thing* port, then a DOREMiDi cable). The BopPad is
  never an output. One active preset = one output, so nothing is sent twice. The engine runs on its own queue; the
  view polls a snapshot at 30 Hz.
- **Presets** (`App/PresetLibrary`, `Model/BuiltInPresets`): six built-ins (AR 1–3, D-THING 1–3) plus the files in
  `~/Documents/AVO BOP/Presets`; a saved file with a built-in's `id` replaces it. SWITCH activates a preset at once
  (unsaved edits of the one left stay for the session); LOAD re-reads a file; SAVE writes one; IMPORT copies a file
  in under a free name; EXPORT writes the active preset anywhere.
- **D-Thing actions** (`shared/params/dthing_params.json` `actions`): a D-Thing quadrant plays a step, the next step,
  Start/Continue/Stop or Fill (CC17 Random while held). Functions the DFAM has no MIDI path to (Pitch, Filter, Decay,
  Modulation Amount) are shown as unavailable with a suggested implementation and send nothing.
- **BopPad** (`BopPad/`): on connect the app reads the pad's presets (edit buffer + slots 1–4) and follows the edit
  buffer: quadrant channels, note filters and the CCs it reads come from what the pad sends (FOLLOW PAD).
  **WRITE TO PAD** sends live edits to the pad's edit buffer so it sends what the rows expect (MATCH PAD TO AVO;
  used pressure/radius sources the pad does not send yet get CC 20–23). Nothing is stored in a pad slot.
  **SELECT** (TRIGGER › PAD & LIBRARY) sends Program Change slot−1 and confirms by reading the pad back; **STORE…** asks first,
  backs the old slot up to `~/Documents/AVO BOP/Backups`, then writes the slot (`22 20`, preset_num 1–4).
  A preset with `hardwareSlot` also SELECTs that slot when switched to (never a write).
- **Device link** (`Link/`): the app answers the AVO BOP Max device on OSC 47480/47481 like the AVO BOP Link helper
  (`docs/LINK.md`): pad status every second, SysEx both ways. The device in Live then shows the pad as connected.
  Skipped when the helper already holds 47480.
- First launch (no saved preset): AR 1. Afterwards the last active preset opens.

## Layout

```
Sources/App/      entry (--probe, --snapshot), AppModel, LiveEngine (engine queue) + LiveOutput, PresetStore/Library, menu bar
Sources/Model/    Preset types, JSON, validation (+ v1 migration), defaults, parameter catalog
Sources/Engine/   MappingEngine (core.js runtime), Routing (channels, encodings), Shaping (value chain), PressureRoll (D16)
Sources/Mapping/  rows and row edits
Sources/Link/     OSC link to the Max device (DeviceLink, OSC encoding + SysEx fragments)
Sources/BopPad/   SysEx (7-in-8 packing, dumps, live edits), fields, FOLLOW/WRITE matching, pad state
Sources/MIDI/     CoreMIDI ports, UMP helpers, HostClock (timestamps)
Sources/Sound/    DrumSampler: the Mac's own drum sound (AVAudioEngine)
Sources/UI/       SwiftUI views (BopPad Editor palette, Lato): tabs, round pad, mapping table, row editor
tests/            assert-based runner (no XCTest), run by test.sh
```

## Pressure roll and the Mac's sound (D16)

- **PRESSURE ROLL** (trigger row editor, Rytm presets; built-in **AR 4 — Snare Roll** has it on D = SD): a tap or a
  hard short hit plays one hit; hit, keep the hand on the pad and press = 1/16 repeats at 140 BPM, pressure sets their
  level; lift = stop at once. Needs the pad to send pressure: WRITE TO PAD (CC 20). Tunables: `AppConstants.Roll`.
- **Mac sound**: with no MIDI output connected, every hit plays on the Mac from the Rytm's INIT one-shots
  (`AppConstants.Sound.folder`); with the Rytm connected it stays silent. A missing folder shows in the status line.

## Known limits

- Quadrants sharing one MIDI channel are told apart by note for hits only;
  pressure/radius on that channel all count as the first quadrant's (contract rule). The window warns when a
  row is affected; give quadrants their own channels in their trigger rows, then WRITE TO PAD.
- Trigger rows cannot be removed (every quadrant plays its track); macros, smoothing and release are kept from the
  preset but not editable here yet.
