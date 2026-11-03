# AVO BOP

Keith McMillen **BopPad** → Elektron **Analog Rytm MKII** performance controller. Pick one of the 12 Rytm instruments,
play it from the BopPad at once, and turn Velocity, Pressure, Radius, Initial and Relative Radius into Rytm CC / NRPN
messages — four modulation slots per instrument, no Send button.

| Part | State |
|---|---|
| `AVO BOP.amxd` + `AVO BOP Out.amxd` (Max for Live MIDI Effects) | Phase 1–4 built and tested in node; **not yet loaded in Live or played on hardware** — see `docs/HARDWARE_TESTS.md` |
| `AVO BOP.app` (SwiftUI menu bar) | Phase 5, not started: it follows the M4L device once that is verified. Spec: `docs/MAPPING.md` + `shared/` |

## Set up in Live

1. `scripts/install.sh` (installs into *User Library › Presets › MIDI Effects › Max MIDI Effect › AVO BOP*).
2. Make the BopPad send the default input profile (`docs/BOPPAD_SETUP.md`): notes + Pressure/Radius/Initial/Relative on CC 20–23.
3. A MIDI track: **MIDI From = BopPad**, Monitor **In**, drop **AVO BOP** on it.
4. Choose an output mode (editor › SETUP):
   - **DIRECT** (default): this track's **MIDI To = Rytm, channel = the Rytm's AUTO channel (14)**. Triggers work for all
     12 instruments. Live sends a track on *one* channel, so modulation CCs reach the Rytm's **active** track: select the
     same track on the Rytm.
   - **SPLIT** (exact): this track's MIDI To = *No Output*. Add one MIDI track per Rytm channel you use, each with
     **AVO BOP Out** (Channel = n) and MIDI To = Rytm on channel n — e.g. ch 14 (AUTO: triggers), 1–12 (track CCs),
     13 (FX). The status strip lists the helpers it hears and warns about missing ones.
5. On the Rytm (MIDI CONFIG › CHANNELS): the track channels in SETUP must match. Your unit had **BD = OFF** on 2026-10-31:
   BD then triggers but takes no CCs (the panel marks it OFF).

## Playing

- **Left-click** an instrument: the BopPad plays it at once. Notes already held finish on the instrument they started on.
- **Right-click** (or ctrl/cmd-click, or double-click) an instrument, or click the note readout: note editor —
  NORMAL (default note 0–11 = track 1–12) or CHROMATIC (notes 12–59, which play the Rytm's **active** track, manual 8.6).
- **MOD rows**: LED = on/off for this instrument; click the text → editor; click the depth = Mod On; wheel = depth.
- **EDIT / SETUP** open the floating editor: source, searchable destination list (78 Rytm parameters from the manual's
  appendix C, machine-aware SYNTH names), Min/Max/Gain/Offset/Curve/Invert/Smoothing/Channel/Release; channels; the
  BopPad input profile; presets; a MIDI monitor.

## Recording and automation

- **Performance (recommended):** arm the AVO BOP track and record: the clip holds the BopPad's own notes and CCs. On
  playback they run through AVO BOP again, so the performance replays **without the BopPad**, can be edited like any
  clip, and still follows later mapping changes.
- **Rendered output:** a second MIDI track with MIDI From = the AVO BOP track (*Post FX*) records the exact outgoing
  Rytm notes and CCs (DIRECT mode, or SPLIT with this track's MIDI To = No Output).
- **Mapping automation:** 41 parameters: *Instrument*, *BD…CB Trigger*, *BD…CB Chromatic Note*, *Mod 1–4 On / Depth /
  Lo / Hi*. Mod Depth scales the slot; Lo/Hi narrow its window (both in % of the slot's Min…Max).

## Develop

`scripts/test.sh` regenerates everything and runs all checks; `node tests/render_preview.js` draws the panels to
`build/preview-*.png`. Layout: `m4l/README.md`. Facts and their sources: `docs/RESEARCH.md`. Decisions: `docs/DECISIONS.md`.
