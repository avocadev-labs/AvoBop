# Still to verify (in Live / on the hardware)

Nothing below has been run; everything else was checked in node (`scripts/test.sh`).

| # | Check | How | If it fails |
|---|---|---|---|
| T1 | Devices load: panel draws, editor window opens (EDIT), textedit types, parameters appear in automation | drag AVO BOP onto a MIDI track | z-order / jsui path: compare with `build/preview-*.png` |
| T2 | Normal trigger note 0–11 on AUTO (14) triggers each track (with BD channel OFF too) | DIRECT, hit the pad on each instrument | switch SETUP › NORMAL to TRACK CH; record which works in RESEARCH.md |
| T3 | Chromatic notes 12–59 on AUTO play the active track (Sound with chromatic enabled) | CHROMATIC on SD, SD active on the Rytm | — |
| T4 | BopPad note-off form and whether Pressure/Radius go to 0 on release | MONITOR page while playing | adjust release handling in core.js |
| T5 | Pressure → Filter Cutoff on CC 74 moves the active track's filter (DIRECT) / BD's filter (SPLIT, BD channel set) | | |
| T6 | Latency: hits feel immediate while the panel animates | play fast rolls | D9: native note path |
| T7 | Blob parameter saves the preset with the set; autosave file appears in ~/Documents/AVO BOP | save, reopen the set | |
| T8 | SPLIT: helpers' hello reaches the main device across tracks; no duplicate notes | 2 helpers (ch 14, 2) | |
| T9 | `[midiinfo]` lists the BopPad port inside M4L (BopPad LED) | unplug/replug | the LED stays "?" — harmless |
| T10 | Right-click on a jsui reaches the device (ctrl flag) or Live keeps it | | use cmd-click / double-click |
| T11 | Import / Export dialogs, `.avobop.json` round trip | | |
| T12 | Each physical quadrant lights its own wedge, and A–D sit where the panel draws them | hit each quadrant | change QUAD_ANGLES / the BopPad preset's channels |

## AVO BOP device — SYNTRX II tab (2026-11-05, docs/SYNTRX.md)

Not yet run: engine and panel are checked in node only (`tests/test_syntrx.js`, `tests/test_devices.js`).

| # | Check | How | If it fails |
|---|---|---|---|
| S1 | Tabs switch without losing either preset; Pad parameters untouched while on SYNTRX II | edit both, switch back and forth, save + reopen the set | `adoptStored` / `selectDevice` |
| S2 | SYNTRX hears the pad: MIDI To = DOREMiDi on the synth's channel, 01 PERCUSSIVE XY, hit A → note | MONITOR page shows `OUT 144 36 …` | channel / Note Offset on the synth |
| S3 | CC 70 / 71 move the joystick CV (pins X → Filter Frequency, Y → Output ch. level 1 set by hand) | press A: Y sweeps; hit B: Y jumps and decays | CC X / CC Y in the synth's MIDI settings |
| S4 | 64 is really "no offset" (the joystick lever's sound is unchanged after RESET CENTRE) | RESET CENTRE with the lever centred | CENTRE on SETUP |
| S5 | No stuck deflection: release, device off, tab switch, preset load all leave the joystick centred | | |
| S6 | MIDI traffic stays thin: ≤ ~100 CC/s per axis during pressure rolls; no audible zipper on Filter Frequency | MONITOR, play rolls | raise SMOOTH or MAX RATE |
| S7 | Live keeps sending the CCs when the jsui is hidden (scheduler = Task, not the frame loop) | collapse the device while playing | |

## AVO BOP app — device presets (2026-11-05)

Done on hardware: **H1** Program Change 0–3 selects BopPad slots 1–4 (firmware 3.0.3; PC on channel 16 and on
channel 1 both worked; the edit buffer read back equal to the chosen slot each time; the pad was restored to slot 1
and slots 1–4 read back unchanged; backup `~/Documents/AVO BOP/Backups/boppad-2026-11-05T12-39-05Z.json`).
Not yet run (simulated only — tests in `app/test.sh` `devices`/`library`):

| # | Check | How |
|---|---|---|
| A1 | AR 1/2/3: each quadrant triggers its track (note 60 on the track channel), C→BD, D→SD, A→RS, B→CP … | ANALOG RYTM tab, hit C D A B |
| A2 | Pressure/radius reach the right track's CC (needs the pad's quadrants on separate channels; WRITE TO PAD) | AR 1, press C: BD filter moves |
| A3 | SELECT in the app shows "Pad slot n active (confirmed by read-back)" | BOPPAD tab |
| A4 | STORE… writes a slot, backup file appears, read-back matches | only with a slot you can lose |
| A5 | No duplicate hits: nothing else (AVO ROUTE, UMH-21, Live) forwards the BopPad to the Rytm at the same time | listen for flams |
| D1 | D-Thing Companion standalone publishes "Companion In (D-Thing)" (verified in CoreMIDI) and AVO BOP picks it | D-THING tab, OUTPUT shows D-Thing Companion |
| D2 | DRUM: C plays step 1, D step 8, A restarts from step 1, B = Random while held | MIDI Mode selected, Clock switch on MIDI |
| D3 | SEQUENCER: C walks steps 1-2-3…, D runs (Companion clock), A stops | |
| D4 | Black-key "next step" notes (still OPEN, see DThingController CAPABILITIES.md) are not used: Step is counted by AVO BOP | |
