# Decisions

**D1 — One engine, plain functions.** All mapping behaviour lives in `m4l/js/core.js` (ES5, no Max calls), driven by
the preset JSON. Max and node run the same file; the Swift app reimplements it against `docs/MAPPING.md` and must pass
`shared/fixtures/mapping.json`. Shared data (parameter DB, presets, fixtures), not shared code, is the contract.

**D2 — Two output modes because Live sends one channel per track.** DIRECT = one track on the Rytm's AUTO channel:
triggers are exact (notes 0–11 / 12–59 are channel-independent in meaning), CCs land on the Rytm's active track.
SPLIT = AVO BOP Out helpers, one per channel, fed through `[s avobop.out]` / `[r avobop.out]` (global names on purpose).
In SPLIT the main track's own output is muted while its MIDI To is a Rytm, so nothing is sent twice.

**D3 — Normal trigger default = AUTO channel, note 0–11.** The manual documents the notes but not the receiving
channel; AUTO is the reading consistent with "12–59 play the active track". The track-channel route is a SETUP option.
Both are listed in `docs/HARDWARE_TESTS.md`.

**D4 — The BopPad's output is its own preset.** AVO BOP reads an input profile (CC 20–23 by default; channel/poly
pressure also accepted as Pressure). Program/bank changes from the BopPad are dropped: on the Rytm they switch
patterns. *Superseded in part by D11 (2026-11-03): AVO BOP now reads and writes the pad's presets.*

**D5 — Live parameters are the truth for performance fields.** Pad A–D Instrument, Trigger and Chromatic Note,
and Mod 1–4 On/Depth/Lo/Hi are hidden `live.*` parameters (automation, Push, recall). The rest of the preset is one
hidden blob parameter, plus an autosave file in `~/Documents/AVO BOP/`. Mod Depth/Lo/Hi are per *slot*, not per
quadrant, so automating them never edits a stored quadrant setting.

**D6 — The panel jsui owns the state; the editor window is a view.** Edits come back as `edit <path> <json>` and go
through `applyEdit` (re-validation of the whole preset), so both UIs share one rule set.

**D7 — Trigger/modulation order.** At a note-on, velocity and initial-radius modulations are sent before the note, so
the hit already carries them. Held notes remember their quadrant and outgoing note: reassigning a quadrant never
strands a note; two quadrants on the same Rytm note release it once, after the last.

**D8 — Thin MIDI.** A destination's value is sent only when it changes; channel OFF destinations are not sent.

**D9 — Latency risk accepted for now.** Max runs `[js]`/`[jsui]` in the low-priority thread, so a BopPad hit waits for
the UI queue. Painting is throttled (33 ms, only when dirty). If hits feel late on hardware, move the note path into
native Max objects with the panel only setting the target note/channel (`docs/HARDWARE_TESTS.md` T6).

**D10 — The BopPad's quadrants are the unit of mapping (preset v2).** Each quadrant A–D owns an instrument, an input
channel (+ optional note filter), trigger settings and four slots; instruments keep only the loaded machine, which is a
property of the Rytm track. Input is routed by channel (the BopPad sends each quadrant on its own channel). The
on-screen order A–D clockwise from the top left is an assumption (QUAD_ANGLES in panel.js) until checked on the pad.
Editor edits swap the preset in place instead of reloading it, so tweaking a slot mid-performance never cuts notes.

**D11 — AVO BOP talks to the BopPad through a helper (2026-11-03, user request: "make it speak with each other").**
Live filters SysEx, so `link/main.swift` (AVO BOP Link, a LaunchAgent) owns the pad's SysEx and relays it as OSC on
localhost; Max talks to it with native `[udpsend]`/`[udpreceive]` (no Node for Max: unreliable in the other devices).
The device speaks the BopPad Editor's own protocol (`docs/BOPPAD_PROTOCOL.md`), byte-checked against the editor's
template and examples. FOLLOW PAD (default on) makes the input profile follow the pad's edit buffer; MATCH PAD TO AVO
is the explicit opposite direction, so the two never fight over the same field. The pad preset stays as its 448 raw
fields so reserved and firmware bytes round-trip untouched. The link is optional: without it everything else works.

**D12 — The BopPad Editor's look (2026-11-03, user request: "fit BopPad's software interface").** Both UIs use the
editor's palette (flat #2d2d2d, #646464 panels, white text, Lato) and its quadrant colours (A #00adef, B #9a6aad,
C #ec008c, D #f1592a): the accent is the quadrant being edited, the panel's pad wedges carry their own colour. The
editor's BOPPAD page follows the BopPad Editor's layout: presets/destination, A–D note columns, voice settings,
modline table, device settings. Solo, the 128-key keyboard, user curve tables and the preferences modal are left out.

**D13 — The standalone app shows mappings as rows over preset v3 (2026-11-04, user request: "see clearly which BopPad
element touches which CC").** `app/` ports core.js/boppad.js to Swift (fixtures pass) instead of a new format: a row
= a quadrant's trigger or one enabled slot, so files stay shared with the Max device. A row aimed at another track than
its quadrant's uses the slot's channel override (that track's channel); FX/PERF rows follow the scope. The app follows
the pad's edit buffer for the input side (channels, note filters, CCs), and WRITE TO PAD writes MATCH PAD TO AVO as
live edits, adding CC 20–23 for used sources the pad does not send, so writing never silences a row. First launch
mirrors the pad found on 2026-11-04 (notes 3/1/0/4 on ch14 → CP/SD/BD/BT).

**D14 — Device presets, tabs and the pad's slots (2026-11-05, user request "device-aware preset system").** The app
gets BOPPAD / ANALOG RYTM / D-THING tabs and six built-in presets in the play order C → D → A → B (AR 1–3 drum
groups; D-THING 1–3 DRUM / SEQUENCER / MODULATION). Preset files stay version 3 with optional `id`, `destination`,
`hardwareSlot`, `profile`, and per quadrant `label` / `action`, so the Max device keeps reading them (it drops the
extra keys) and no saved file needs migrating. AR presets trigger with note 60 on each track's channel, the route the
user heard work on 2026-11-05. D-Thing actions are data (`dthing_params.json` `actions`): only messages the unit
handles (DOC + fw 1.9) are sent; Pitch / Filter / Decay / Modulation Amount have no MIDI path on a DFAM and are shown
as unavailable with a suggested MIDI-to-CV implementation, never simulated. D-Thing output prefers the D-Thing
Companion standalone's virtual input *Companion In (D-Thing)*, which turns the messages into the Companion's own
controls (Run starts its clock, CCs move its knobs). Hardware slots: SELECT = Program Change (measured: PC 0–3 =
slots 1–4), confirmed by read-back; STORE is the only slot write, confirmed in a dialog and preceded by a backup.
Software presets never write to the pad. The BopPad is never an output (the running build had its output set to it).

**D15 — SYNTRX II tab and expressive joystick engine (2026-11-05, user request "SYNTRX II expressive performance
integration").** The Max device gets DEVICE tabs RYTM / SYNTRX II / D-THING and keeps one preset per device (`bank`,
saved as an `avobop.session` blob and autosave; single-preset sets and autosaves still load). The SYNTRX engine lives in
its own pure ES5 module `m4l/js/syntrx.js` instead of `core.js`, so the Rytm / D-Thing contract (`docs/MAPPING.md`,
`shared/fixtures/mapping.json`) and the Swift port stay unchanged; `docs/SYNTRX.md` is its contract. The only MIDI
path into the synth's modulation is joystick CC X / CC Y (firmware defaults 70 / 71, 64 = no offset): AVO BOP never
claims to set matrix pins and presets only suggest them. Several pads on one axis combine by a per-axis policy (LAST /
MAX / SUM / AVERAGE) with deterministic tie-breaks; CCs are deduplicated and rate-limited per axis; every path that
could leave the joystick deflected (reset, CC/channel change, device off, preset load, tab switch) re-centres it.
The Pad Instrument / Trigger / Note Live parameters belong to the Rytm / D-Thing presets and are left alone while the
SYNTRX plays; the Mod 1–4 macros act on every device. AVO BOP now also plays D-Thing presets (D-THING tab).

**D16 — Pressure roll and the Mac's own sound (2026-11-24, user request "pressure-controlled snare roll").** App only
(`app/Sources/Engine/PressureRoll.swift`, `App/LiveEngine.swift`); `core.js`, the fixtures and the Max device are
unchanged, and a quadrant's `roll: true` is written to the preset file only when on. A roll quadrant's hit goes out
through MappingEngine at once as before; the roll adds repeats of the same trigger note (off then on, so every on has
one off) when the note is still held 150 ms after the strike AND the smoothed pressure (40 ms one-pole) reaches 0.25.
That arm time plus the smoothing keep a tap and a hard short strike (a pressure spike) to one hit. Repeats sit on a
1/16 grid at 140 BPM counted from app start (the app has no clock yet; reuse Live's or the Rytm's later). Velocity
follows the pressure (0.12 → 24, 1.0 → 127); pressure under 0.12 pauses the roll until it rises again. A strict
dispatch timer ran up to 15 ms late under load, so each repeat is decided 25 ms ahead and sent with its exact time
(CoreMIDI timestamp, AVAudioPlayerNode start time); a release unschedules what is pending (MIDIFlushOutput + stopping
waiting voices) and hands other quadrants' repeats out again. WRITE TO PAD counts a roll as using pressure (CC 20).
Built-in AR 4 — Snare Roll = AR 1 with the roll on D (SD); AR 1–3 are unchanged. The Mac's sound (`Sound/DrumSampler`):
the Rytm's INIT one-shots from the SamplePad 4 "Rytm Mono Short" set, played only for note-ons no MIDI output took, so
it never doubles a connected Rytm.

**D17 — Two tabs: TRIGGER and PLAYING (2026-11-24, user request).** The window is one compact top bar (tabs, kit =
software preset, tempo, SAVE, ports) over exactly two tabs; PLAYING opens by default. Both tabs are pure views of the
one AppModel/LiveEngine: the pad's input is wired once in AppModel.init, no view opens MIDI or sends on appear, so a
tab switch never adds a listener or retriggers, and a held note or roll keeps going and ends on release from either
tab (`--selftest` checks this, plus one note-on per strike). The engine counts strikes at the note-on (roll repeats
and D-Thing action messages are not strikes); the snapshot carries the last strike's velocity (bright for 3 s, then
dimmed), `rolling` and the repeats since the strike. The D16 constants become defaults: each quadrant may set its own
`rollThreshold` (start pressure; stop = start − 0.13) and `rollHoldMs`, each written only when not the default, and a
kit has a `tempo` (40–300, default 140) for its 1/16 grid. Older files load unchanged. The app's own gestures (TEST
TAP / HOLD, AUDITION, the PLAYING tiles) are the byte stream the pad would send (`Engine/Gestures.swift`), so they
take the pad's path and sound through the Rytm or the Mac sampler alike. The former BOPPAD page is a sheet (PAD &
LIBRARY…); the device preset lists became the kit menu.

**D18 — Native Expression Profile (2026-11-24, user request "AVO BOP Native Expression Profile").** The pad sends
every sensor stream raw and AVO BOP does all interpretation, so expression modes switch in software, never by pad
preset changes. Profile (`BopPad/NativeProfile.swift`, built on the pad's current fields so sensitivity, density,
gain and unknown bytes stay): quadrant q on channel q+1, its note with linear velocity 1–127, CC 20–23 = pressure /
radius / initial radius / relative radius (linear, unity gain, 0–127), modline 6 = Pitch Bend from one chosen source
(a channel has one Pitch Bend) to measure whether 14-bit output carries more than 7 bits of sensor. Written to the
edit buffer only, by live edits (0x21, hardware-verified), after a backup of the edit buffer and slots 1–4 to
`Backups/native-<time>/`; stored slots are never written. `AVO BOP --native backup | apply [source] | restore
[folder] | capture <s> <file>`; restore defaults to the newest backup that is not itself a Native profile. Firmware
and the MIDI Expander field are out of scope. Measurements: `research/analyze_capture.py`, results in
docs/EXPRESSION_RESEARCH.md.

**D19 — Expression layer and the Expression Lab (2026-11-24, user brief "Expressive Performance Engine").**
`Sources/Expression/` is independent of every sound engine: `ExpressionInput` turns the Native profile's MIDI into
per-quadrant conditioned streams (calibration floor/ceiling, dead zone, power curve, 1€ adaptive smoothing: 2 Hz at
rest, β 5, 10 Hz derivative, so ±2 LSB hold jitter drops ~10× and a full step lands within 12 ms) and feeds a
`GestureDetector` per quadrant. Gestures are features of the measured stream, not separate hardware events: STRIKE
(note-on), PRESS (held ≥ 0.12 s with pressure ≥ 0.15), SLIDE/BEND (radial displacement ≥ 0.08 from where the finger
settled, 30 ms after landing: the radius jumps on the first frame), SCRUB (also moving ≥ 0.8/s), ROLL (≥ 3 strikes
< 0.13 s apart), CHOKE (soft landing < 0.25 that squeezes ≥ 0.45 within 90 ms), RELEASE (note-off, speed = pressure
lost per second over the last 4 frames). SLIDE, BEND and SCRUB are one physical motion; the expression mode decides
which reading it uses. All thresholds are per quadrant. The lab runs on the engine queue (no UI work there); the
EXPRESSION tab reads a snapshot (`queue.sync`) only while shown. Pressure noise is measured as raw − processed so a
deliberate swell is not counted. Calibration is in memory only until expression presets (stage 6) give it a file.

**D20 — SOUND tab: did each strike come back as sound? (2026-11-30, user request "SOUND AUDIO detector").**
The app listens to one audio input (the Rytm's return on the interface; any CoreAudio input, one channel or the
loudest of all) through an input-only AUHAL (`Sound/AudioInput.swift`), so the Mac drum sampler's output is never
touched. The audio thread only cuts 64-frame slices (1.3 ms at 48 kHz) into peak values stamped on the engine clock
(callback host time − device latency − safety offset). `Detect/SoundCheck.swift` (pure, `tests/SoundCheckTests.swift`):
a sound starts when a slice reaches the threshold (default −45 dBFS) AND is ≥ 6 dB over an envelope that falls
60 dB/s (so a retrigger over a ringing tail counts; 30 ms refractory); its peak is the loudest slice in the next
20 ms. A strike (the engine's note-on send time, read from the live snapshot's strike count) is HEARD when a sound
starts within −3 ms … +window (default 250 ms), latency = start − send; SILENT when the window plus 60 ms slack passes
without one. Strikes and slices may arrive in any order (strikes are read at 30 Hz), so sounds are kept 2 s and
matched in `evaluate`. One mono input cannot tell sources apart: a sound answers every strike whose window holds
it; a sound no strike claims counts as a stray. Roll repeats are not checked (only strikes). Settings (LISTEN,
input UID, channel, threshold, window) live in UserDefaults; recording needs Microphone access
(NSMicrophoneUsageDescription). `--sound-probe [s] [device] [ch]` records headless; macOS hands a process without
Microphone access exact zeros.
