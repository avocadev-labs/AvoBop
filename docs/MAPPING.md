# Mapping behaviour — the contract for every AVO BOP implementation

Reference implementation: `m4l/js/core.js`. Executable spec: `shared/fixtures/mapping.json` (every implementation must
produce exactly those bytes). Data: `shared/params/rytm_params.json`, presets `*.avobop.json`.

## Preset (`format: "avobop.preset"`, `version: 1`)

```
name, selected (0–11)
global: outputMode direct|split · autoChannel 1–16 (14) · fxChannel 0–16 (13) · perfChannel 0–16 (15)
        trackChannels[12] 0–16 (1–12; 0 = OFF) · normalTriggerChannel auto|track · chromaticChannel auto|track
        input: channels[] (empty = any) · pressure/radius/initialRadius/relativeRadius:
               {type: cc|chanpressure|polypressure|pitchbend|none, cc} (CC 20/21/22/23)
               acceptChannelPressure, acceptPolyPressure (true)
instruments[12] (BD SD RS CP BT LT MT HT CH OH CY CB):
        machine ("" or one of trackMachines[id]) · triggerMode normal|chromatic · triggerNote 0–127 (= index)
        chromaticNote 12–59 (36) · mods[4]
mods[i]: enabled · source off|velocity|pressure|radius|initialRadius|relativeRadius · dest (param id)
        min · max (0–16383, clamped to the param range) · gain 0–4 · offset −1…1 · curve linear|exp|log|scurve
        invert · smoothing 0–0.99 · channel 0–16 (0 = by scope) · release hold|base|original · base · original|null
```

Validation fills missing fields with defaults, drops unknown ones, and reports each bad field (the default is used).
A file with another `format` or a newer `version` is refused. A slot without source or destination is disabled.

## Input

- Messages on channels outside `input.channels` (when not empty) are ignored. System messages and Program/Bank
  changes are dropped.
- Note-on with velocity > 0 = hit; note-off or note-on velocity 0 = release.
- Expression: a message matching a source's spec sets that source (0–1). Unmatched channel/poly pressure counts as
  Pressure when accepted. Sources are kept per input channel (= BopPad quadrant).
- Initial Radius = the pad's own message when it sends one, else the radius at the hit. Relative Radius = the pad's own
  when sent, else `0.5 + (radius − initial)/2`, clamped.

## Trigger

On a hit (input ch c, note n, velocity v), instrument = `selected`:
1. velocity = v/127; evaluate the instrument's velocity and initialRadius slots (their CCs go first).
2. Target: normal → note `triggerNote` on AUTO (or the track channel); chromatic → `chromaticNote` on AUTO (or track).
   Channel 0 → no note is sent.
3. Remember (c, n) → (instrument, out channel, out note); count holders per outgoing note.
A re-hit of a held (c, n) releases it first. On release: note-off `[0x80+ch−1, note, 0]` when the last holder lets go;
when the instrument has no held notes left, its slots apply their release behaviour.

Expression goes to the instrument of the newest held note on that input channel, else to `selected`.

## Modulation value

```
x = source (0–1) → invert (1−x) → curve (exp x², log √x, scurve 3x²−2x³) → clamp(x·gain + offset, 0, 1)
  → x·macro.depth → macro.lo + x·(macro.hi − macro.lo) → round(min + x·(max − min))
```
Macros (Live parameters Mod N On/Depth/Lo/Hi) are per slot, not per instrument; Mod N Off silences slot N everywhere.

Destination channel: slot.channel if > 0, else by the parameter's scope: track → trackChannels[instrument],
fx → fxChannel, perf → perfChannel; 0 = not sent. A value equal to the last one sent to (channel, parameter) is not
resent. Encodings: `cc` `[B0+ch−1, cc, v]`; `cc14` MSB CC then LSB CC; synth slots marked `fine` for the instrument's
machine go out as NRPN 14-bit `CC99 msb, CC98 lsb, CC6 v>>7, CC38 v&127` with range 0–16383.

Smoothing s > 0: the first value goes out at once; later targets are approached by
`y += (target − y)·(1 − s^(dt/10 ms))`, snapping when within 0.5, values sent as they change.

Release: hold = nothing; base = send `base`; original = send `original` when known, else hold. Smoothing state ends.

## Panic

Device off / preset load / removal: note-off for every sounding outgoing note; all held state cleared.
