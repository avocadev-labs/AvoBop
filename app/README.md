# AVO BOP app (macOS, SwiftUI)

A standalone BopPad → Analog Rytm MKII mapper: one row per mapping, the BopPad gesture with a live meter on the left,
the Rytm track / section / parameter, the exact MIDI message and channel on the right. A row glows in its quadrant's
colour when its message goes out (outlined only, value in parentheses, when no output is connected).

![AVO BOP](docs/screenshot.png)

## Commands

| Task | Command |
|---|---|
| Build `build/AVO BOP.app` (no install) | `sh app/build.sh` (`--debug` for -Onone) |
| Tests (fixtures, validation, BopPad SysEx, rows) | `sh app/test.sh` |
| Check against the real pad (headless) | `"build/AVO BOP.app/Contents/MacOS/AVO BOP" --probe` |
| Render the window to a PNG | `"build/AVO BOP.app/Contents/MacOS/AVO BOP" --snapshot app/docs/screenshot.png` |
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
- **MIDI** (`MIDI/`): listens to the port named *BopPad*, sends to the first destination whose name contains *Rytm*
  (or the one picked under OUTPUT). The engine runs on its own queue; the view polls a snapshot at 30 Hz.
- **BopPad** (`BopPad/`): on connect the app reads the pad's presets (edit buffer + slots 1–4) and follows the edit
  buffer: quadrant channels, note filters and the CCs it reads come from what the pad sends (FOLLOW PAD).
  **WRITE TO PAD** sends live edits to the pad's edit buffer so it sends what the rows expect (MATCH PAD TO AVO;
  used pressure/radius sources the pad does not send yet get CC 20–23). Nothing is stored in a pad slot.
- First launch (no saved preset): A→CP, B→SD, C→BD, D→BT on the pad's notes 3/1/0/4, channel 14 — the pad's setup
  on 2026-11-04. Afterwards the last loaded/saved preset opens.

## Layout

```
Sources/App/      entry (--probe, --snapshot), AppModel, LiveEngine (engine queue), PresetStore, constants
Sources/Model/    Preset types, JSON, validation (+ v1 migration), defaults, parameter catalog
Sources/Engine/   MappingEngine (core.js runtime), Routing (channels, encodings), Shaping (value chain)
Sources/Mapping/  rows and row edits
Sources/BopPad/   SysEx (7-in-8 packing, dumps, live edits), fields, FOLLOW/WRITE matching, pad state
Sources/MIDI/     CoreMIDI ports, UMP helpers
Sources/UI/       SwiftUI views (BopPad Editor palette, Lato)
tests/            assert-based runner (no XCTest), run by test.sh
```

## Known limits

- Quadrants sharing one MIDI channel (the pad's current setup: all on 14) are told apart by note for hits only;
  pressure/radius on that channel all count as the first quadrant's (contract rule). The window warns when a
  row is affected; give quadrants their own channels in their trigger rows, then WRITE TO PAD.
- Trigger rows cannot be removed (every quadrant plays its track); macros, smoothing and release are kept from the
  preset but not editable here yet.
