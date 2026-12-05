# Mapping behaviour — the contract for every AVO BOP implementation

Reference implementation: `m4l/js/core.js`. Executable spec: `shared/fixtures/mapping.json` (every implementation must
produce exactly those bytes). Data: `shared/params/rytm_params.json`, `shared/params/dthing_params.json`, presets
`*.avobop.json`.

## Preset (`format: "avobop.preset"`, `version: 3`)

```
target rytm|dthing (absent = rytm; `syntrx` presets have their own schema: docs/SYNTRX.md, M4L only) · name, selected (0–3: the quadrant the UI edits; playing never depends on it)
global: outputMode direct|split · autoChannel 1–16 (14) · fxChannel 0–16 (13) · perfChannel 0–16 (15)
        trackChannels[12] 0–16 (1–12; 0 = OFF) · normalTriggerChannel auto|track · chromaticChannel auto|track
        input: pressure/radius/initialRadius/relativeRadius:
               {type: cc|chanpressure|polypressure|pitchbend|none, cc} (CC 20/21/22/23)
               acceptChannelPressure, acceptPolyPressure (true)
instruments[12] (BD SD RS CP BT LT MT HT CH OH CY CB): machine ("" or one of trackMachines[id])
quadrants[4] (A B C D — the BopPad's physical quadrants):
        channel 1–16 (A–D = 1–4) · note −1–127 (−1 = any; a filter for quadrants sharing a channel)
        instrument 0–11 (A BD, B SD, C CH, D OH) · triggerMode normal|chromatic
        triggerNote −1–127 (−1 = the instrument's track note 0–11) · chromaticNote 12–59 (36) · mods[4]
mods[i]: enabled · source off|velocity|pressure|radius|initialRadius|relativeRadius · dest (param id)
        min · max (0–16383, clamped to the param range) · gain 0–4 · offset −1…1 · curve linear|exp|log|scurve
        invert · smoothing 0–0.99 · channel 0–16 (0 = by scope) · release hold|base|original · base · original|null
```

Optional (D14, still version 3): `id` (stable identity; built-ins ar1–ar3, dt1–dt3) · `destination` (output port
name, "" = automatic for the target) · `hardwareSlot` 0–4 (BopPad slot selected by Program Change on switch, 0 =
none) · `profile` {device, version} (written, derived from target) · per quadrant `label` (≤24 chars) and, for
`dthing`, `action` (an id of `dthing_params.json` `actions`; "" = trigger). An action's `kind`: step = the
quadrant's step note · next = the step after the last one sent (AVO BOP counts 1–8) · start/continue/stop = FA/FB/FC
· fill = CC17 band 5 on the hit, band 0 when the quadrant's last hit ends (also on a preset load) · none = sends
nothing (unavailable on the hardware). Velocity/initial-radius slots still go out before the action.

Validation fills missing fields with defaults, drops unknown ones, and reports each bad field (the default is used).
A file with another `format` or a newer `version` is refused. A slot without source or destination is disabled.
Version 1 (per-instrument settings) migrates: quadrant A gets the v1 selected instrument and its trigger/mod settings;
B–D keep their default instruments and adopt those instruments' v1 settings. Versions 1–2 have no `target`: Rytm.

### Target `dthing` (the D-Thing M4L device's BOP mode)

The Serendipity D-Thing instead of the Rytm. `instruments[8]` = its steps STEP 1–8; a quadrant's instrument is the step
it plays (A–D = steps 1–4) and `triggerNote −1` = that step's MIDI Mode note (C D E F G A B♭ B = 60 62 64 65 67 69 70 71).
One channel: triggers and every destination (scope `unit`) go to `autoChannel` (1); the D-Thing device then sends on its
own MIDI Channel. No chromatic mode, no machines. Destinations are `dthing_params.json` only: Length CC16 (8 options),
Pattern CC17 and Clock Mult CC18 (7 options each), encoding `band` = option n sent as CC value n·16. For a `band`
destination min/max/base are pulled inside the options. Default slots are all off. Each device refuses the other's
target (AVO BOP plays only `rytm`, D-Thing only `dthing`).

## Input

- The quadrant of a note = the first quadrant with that channel whose note filter is −1 or equal; of any other channel
  message = the first quadrant with that channel. Messages no quadrant claims are ignored, as are system messages and
  Program/Bank changes.
- Note-on with velocity > 0 = hit; note-off or note-on velocity 0 = release.
- Expression: a message matching a source's spec sets that source (0–1) for its quadrant. Unmatched channel/poly
  pressure counts as Pressure when accepted.
- Initial Radius = the pad's own message when it sends one, else the radius at the hit. Relative Radius = the pad's own
  when sent, else `0.5 + (radius − initial)/2`, clamped.

## Trigger

On a hit of quadrant q (input ch c, note n, velocity v):
1. velocity = v/127; evaluate q's velocity and initialRadius slots (their CCs go first).
2. Target: normal → note `triggerNote` (or the instrument's index when −1) on AUTO (or the instrument's track channel);
   chromatic → `chromaticNote` on AUTO (or track). Channel 0 → no note is sent.
3. Remember (c, n) → (q, out channel, out note); count holders per outgoing note.
A re-hit of a held (c, n) releases it first. On release: note-off `[0x80+ch−1, note, 0]` when the last holder lets go;
when q has no held notes left, its slots apply their release behaviour. Expression goes to its quadrant's slots.
Reassigning a quadrant's instrument applies at once to new hits and to expression; held notes end on the Rytm note
they started. Editing a preset field never ends held notes.

## Modulation value

```
x = source (0–1) → invert (1−x) → curve (exp x², log √x, scurve 3x²−2x³) → clamp(x·gain + offset, 0, 1)
  → x·macro.depth → macro.lo + x·(macro.hi − macro.lo) → round(min + x·(max − min))
```
Macros (Live parameters Mod N On/Depth/Lo/Hi) are per slot, not per instrument; Mod N Off silences slot N everywhere.

Destination channel: slot.channel if > 0, else by the parameter's scope: track → trackChannels[the quadrant's instrument],
fx → fxChannel, perf → perfChannel; 0 = not sent. A value equal to the last one sent to (channel, parameter) is not
resent. Encodings: `cc` `[B0+ch−1, cc, v]`; `cc14` MSB CC then LSB CC; synth slots marked `fine` for the instrument's
machine go out as NRPN 14-bit `CC99 msb, CC98 lsb, CC6 v>>7, CC38 v&127` with range 0–16383.

Smoothing s > 0: the first value goes out at once; later targets are approached by
`y += (target − y)·(1 − s^(dt/10 ms))`, snapping when within 0.5, values sent as they change.

Release: hold = nothing; base = send `base`; original = send `original` when known, else hold. Smoothing state ends.

## Panic

Device off / preset load / removal: note-off for every sounding outgoing note; all held state cleared.
