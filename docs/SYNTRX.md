# SYNTRX II target — expressive joystick control from the BopPad

Reference implementation: `m4l/js/syntrx.js` (tests: `tests/test_syntrx.js`, panel wiring in `tests/test_devices.js`).
Max for Live only: AVO BOP.app does not play `target: "syntrx"` presets yet (its Swift engine ports `core.js`).

## What the synth receives (firmware 1.05)

Source: `~/Documents/Research/syntrx2-firmware-re/MIDI_RX_ANALYSIS.md` (decompiled receive path, VERIFIED rows) and the
Erica manual (2023-05). The synth has DIN MIDI IN + THRU only: no MIDI out, no USB, no Identity reply — nothing AVO BOP
sends is ever confirmed. Here it hangs on a DOREMiDi USB-MIDI cable.

| Message | Effect |
|---|---|
| Note on / off | note stack; velocity stored. Notes below the synth's *Note Offset* setting are ignored |
| CC X / CC Y | settings +0x0B / +0x0C, **defaults 70 / 71**, assignable on the synth. Value v → joystick CV offset `(v − 64) · 512`: **64 = no offset** |
| CC 1, pitch bend, CC 0/32 + PC (patch recall), CC 123, clock | handled; AVO BOP sends none of them |
| aftertouch, other CCs, SysEx | ignored |

The joystick CCs **add to the joystick's CV**; the lever does not move. What the joystick modulates is set only by the
matrix pins on rows 15 (Joystick Y) and 16 (Joystick X) — MIDI cannot set pins (no SysEx in 1.05), so presets list
*suggested* pins for the player to set by hand. No analogue parameter is MIDI-addressable except through those rows.
Receive channel: a per-slot setting, 0 = omni (INFERRED); AVO BOP's CHANNEL must match it.

Live sends a track's MIDI on its MIDI To channel. DIRECT: MIDI To = the SYNTRX cable on CHANNEL, so per-pad OUT CH
only works in SPLIT (one AVO BOP Out per channel, as for the Rytm).

## Preset (`target: "syntrx"`, format `avobop.preset` version 3)

```
name, id, notes (≤400 chars), selected 0–3
global: outputMode direct|split · channel 1–16 (1) · ccX / ccY 0–119 (70 / 71, must differ) · center 0–127 (64)
        policyX / policyY last|max|sum|average · smooth 0–2000 ms (0) · envScale 0.25–4 (1) · rateMs 2–100 (10)
        input: the same BopPad input profile as the other targets (docs/MAPPING.md)
quadrants[4]: channel 1–16, note −1–127 (input side, as docs/MAPPING.md) · noteOn · outNote 0–127 · outChannel 0–16
        (0 = global channel) · velocityCurve / pressureCurve linear|exp|log|scurve · label · mods[4]
mods[i]: enabled · source off|velocity|pressure|radius|initialRadius|relativeRadius · axis x|y|xy
        min / max 0–127 (min > max = downward) · curve · invert · random 0–1
        env {on, attack, decay (ms), amount 0–1, curve, retrigger restart|legato}
        slew {rise, fall (ms for a full 0–127 sweep, 0 = instant), amount 0–1}
        ret {mode hold|center|base|timed, base 0–127, time ms}
matrix: suggested pins [{source, dest, gain 1|0.7|0.3}] by the matrix's own row / column names
```

## Behaviour

**Hit** (note-on of quadrant q): velocity = response(v/127); every enabled slot of q activates as one *touch*
(random offset drawn, envelope started); the joystick CCs go out **before** the note; the note goes out when `noteOn`,
with velocity `max(1, round(127 · response))`. A pad with notes off still moves the joystick.

**Slot value** each step:
`x = source (frozen at release in HOLD) → env: x·(1 − amount + amount·level) → +random → invert → curve → ·macro depth
→ macro lo..hi → min + x·(max − min)`, then the slew limiter (rise / fall), blended by slew amount.
Envelope: attack 0→1 linear, decay 1→0 shaped by its curve; times × envScale; LEGATO restarts from the current level.

**Expression** moves a quadrant's slots while it is held, and marks them as the latest touch. A quadrant that has
never sent a note follows its expression directly (BopPad presets without notes). Expression arriving after the
release is ignored, so trailing zeros cannot pull a returned slot.

**Release** (the quadrant's last note ends): HOLD keeps the value until the next hit or RESET · CENTER slews back to
the centre and then lets go of the axis · BASE slews to `base` and rests there · TIMED glides linearly to `base` in
`time` ms (base 64 = the centre: then lets go). Only a slot back at the centre stops contributing.

**Axis mix** (per axis, over the active slots on it): LAST = the latest touch (slots of one touch: the larger
deflection) · MAX = the largest deflection from the centre (equal: the latest touch) · SUM = centre + Σ deflections,
clipped 0–127 · AVERAGE = mean value. No active slot = the centre. Then output smoothing (one pole, `smooth` ms).

**Traffic**: a CC is sent only when the rounded value changes, at most once per `rateMs` per axis (a hit may send at
once); the scheduler (10 ms) runs only while something moves. An axis is first sent when a slot engages it.

**Never stuck**: RESET CENTRE, a change of CHANNEL / CC X / CC Y / CENTRE, device off, preset load and a device-tab
switch end every slot and send the centre on the CCs that were deflected (the old ones on a CC change); the last
three also end sounding notes. Mod N Off (Live parameter) silences slot N at once.

## Factory presets (`SYNTRX_FACTORY`)

| # | Name | Pads (slots 1 / 2) | Behaviour | Suggested pins |
|---|---|---|---|---|
| 01 | PERCUSSIVE XY | A vel→X, pres→Y · B vel→Y, rad→X · C rad→X, pres→Y · D vel→X, rel→Y | env 160 ms exp, fall slew 40 ms, CENTER, mix MAX/MAX | X → Filter Frequency 1 · Y → Output ch. level 1 1 |
| 02 | ACID PRESSURE | A pres→X, rad→Y · B vel→X, pres→Y · C init→X, pres→Y · D rel→X, pres→Y | slew 40/160 ms, TIMED 450 ms glide-back, D = HOLD, pressure log | X → Filter Frequency 1 · Y → Oscillator Shape 0.7 |
| 03 | DRONE MORPH | A pres→X, rad→Y · B pres→Y, rad→X · C rel→X, pres→Y · D init→Y, pres→X | notes off, slew 900/2500 ms, HOLD, smooth 120 ms, AVERAGE, depth per pad | X → Oscillator frequency 1 0.3 · Y → Filter Frequency 1 |
| 04 | RHYTHMIC CHAOS | A vel→X & vel→Y(down) · B −vel→X, pres→Y(down) · C rad→X, −vel→Y(down) · D −pres→X(down), rel→Y | env 90 ms, RANDOM 35 %, fall 15 ms, CENTER, X SUM / Y LAST | X → Oscillator frequency 2 0.7 · Y → Filter Frequency 1 |
| 05 | XY DRUM MACHINE | A vel→X, pres→Y · B vel→Y, init→X · C pres→X, rel→Y · D vel→X+Y, pres→Y | notes 36/50/62/74, curves linear/exp/log/S, decays 120/250/60/500 ms, releases CENTER/TIMED 200/BASE 40/TIMED 600 | X → Filter Frequency 1 · Y → Output ch. level 1 1 |

A fresh device's SYNTRX tab starts on 01; RESET on that tab loads 01.
