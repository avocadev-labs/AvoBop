# AVO BOP

Keith McMillen **BopPad** → Elektron **Analog Rytm MKII** performance controller. Each of the BopPad's four quadrants
plays one of the 12 Rytm instruments, and turns Velocity, Pressure, Radius, Initial and Relative Radius into Rytm CC /
NRPN messages — four modulation slots per quadrant, no Send button.

| Part | State |
|---|---|
| `AVO BOP.amxd` + `AVO BOP Out.amxd` (Max for Live MIDI Effects) | Phase 1–4 built and tested in node; the v1 panel loaded and drew in Live 12 (2026-11-03); **not yet played on hardware** — see `docs/HARDWARE_TESTS.md` |
| `AVO BOP.app` (standalone SwiftUI mapper, `app/`) | Built and tested against the fixtures; `--probe` read the real BopPad 2026-11-04; **not yet played into a Rytm** — see `app/README.md` |

## Set up in Live

1. `scripts/install.sh` (installs into *User Library › Presets › MIDI Effects › Max MIDI Effect › AVO BOP*).
   Optional: `scripts/install_link.sh` installs AVO BOP Link, which lets the editor's BOPPAD page read and write the
   BopPad's presets (`docs/LINK.md`).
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

The panel has three parts, left to right: **the BopPad** (four quadrants A–D, laid out like the circular pad; each shows
its instrument and glows while it receives MIDI), **the 12 Rytm instruments**, and **the selected quadrant's four MOD
slots**. Every quadrant keeps its own instrument, trigger note, input channel and modulations.

- **Click a quadrant** to edit it; **click an instrument** to assign it to that quadrant (letters on the keys show which
  quadrants use each instrument). Changes apply at once; held notes finish on the Rytm note they started.
- **Right-click** (or ctrl/cmd-click, or double-click) a quadrant or instrument, or click the note readout: note
  editor — NORMAL (TRACK NOTE = the instrument's own 0–11, or any explicit note) or CHROMATIC (notes 12–59, which play
  the Rytm's **active** track, manual 8.6).
- The strip under the instruments shows the quadrant's input channel (wheel to change; INPUT page for note filters)
  and trigger channel.
- **MOD rows**: LED = on/off for this quadrant; click the text → editor; click the depth = Mod On; wheel = depth.
- **EDIT / SETUP** open the floating editor: source, searchable destination list (78 Rytm parameters from the manual's
  appendix C, machine-aware SYNTH names), Min/Max/Gain/Offset/Curve/Invert/Smoothing/Channel/Release; quadrant
  switch A–D; channels; the quadrants' input channels and the BopPad input profile; presets; a MIDI monitor.

## Recording and automation

- **Performance (recommended):** arm the AVO BOP track and record: the clip holds the BopPad's own notes and CCs. On
  playback they run through AVO BOP again, so the performance replays **without the BopPad**, can be edited like any
  clip, and still follows later mapping changes.
- **Rendered output:** a second MIDI track with MIDI From = the AVO BOP track (*Post FX*) records the exact outgoing
  Rytm notes and CCs (DIRECT mode, or SPLIT with this track's MIDI To = No Output).
- **Mapping automation:** 28 parameters: *Pad A–D Instrument*, *Pad A–D Trigger*, *Pad A–D Chromatic Note*, *Mod 1–4
  On / Depth / Lo / Hi*. Mod N acts on slot N of every quadrant; Depth scales it, Lo/Hi narrow its window (in % of
  the slot's Min…Max).

## Develop

`scripts/test.sh` regenerates everything and runs all checks; `node tests/render_preview.js` draws the panels to
`build/preview-*.png`. Layout: `m4l/README.md`. Facts and their sources: `docs/RESEARCH.md`. Decisions: `docs/DECISIONS.md`.
