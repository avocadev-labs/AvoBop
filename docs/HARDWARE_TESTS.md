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
