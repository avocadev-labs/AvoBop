# AVO BOP Expressive Performance Engine — plan

Goal: make the BopPad a playable expressive percussion instrument. The stock firmware sends every sensor stream
(Native Expression Profile, D18); AVO BOP interprets it. Order follows the user's brief (2026-11-24): measure first,
then the lab, then the engine, then modes, then the PLAYING integration. Each stage is one PR-sized branch stacked on
`expression-lab` (off `two-tabs`).

| # | Stage | Contents | Status |
|---|---|---|---|
| 1 | Native profile + capture | NativeProfile, `--native backup/apply/restore/capture`, analyze_capture.py | done 56a3584 |
| 2 | Hardware research | captures per protocol (below), EXPRESSION_RESEARCH.md: rate, resolution, PB vs CC, latency, jitter, release, quadrant differences | capture 1 done; protocol capture still needed (play it in the EXPRESSION tab) |
| 3 | Signal conditioning | `Expression/` pure core: per-quadrant calibration (min/max), dead zone, response curve, adaptive smoothing (1€ filter), raw + processed kept side by side; replays captures in tests | done |
| 4 | Gesture detector | STRIKE / PRESS / SLIDE / BEND / ROLL / SCRUB / RELEASE / CHOKE state machine per quadrant, thresholds per quadrant, verified against labelled captures | done (D19); SCRUB fixed on capture 1, rest awaits real playing |
| 5 | Expression Lab (EXPRESSION tab) | live graphs per source, raw MIDI monitor, min/max, update rate, processing latency, jitter, calibration + curve + dead zone + smoothing editors per quadrant, gesture lights | done (D19), not yet tried on the pad |
| 6 | Modulation matrix + modes | assignments (source, destination, amount, min/max, curve, bipolar, invert, smoothing, enable), many-to-many; DRUM / BEND / REPEAT first, then FILTER / TEXTURE / FX / CUSTOM; per-quadrant + global mode, switch without stuck notes or jumps (targets glide to the new mode's value) | |
| 7 | Sound destinations | the Mac sampler grows per-voice parameters (gain, decay, pitch, filter, start position) rendered in its own AVAudioSourceNode; MIDI / Rytm destinations through the existing Routing | |
| 8 | PLAYING integration | compact mode selector per tile in quadrant colours, expression presets saved apart from kits | |

Architecture rules (brief §7): pad input → engine queue (conditioning, gestures, matrix: no UI, no allocation per
message) → outputs (MIDI timestamped; audio render thread reads parameter targets lock-free and smooths per
sample). The UI only reads snapshots. The expression engine knows destinations by id, never the sound engine.

## Capture protocol (per quadrant, A → D)
1. 8 strikes, very soft → very hard, at the centre.
2. 6 medium strikes from the centre out to the rim.
3. Press and hold as still as possible, ~3 s.
4. Hold, slowly squeeze harder and back off, twice.
5. Hold and slide slowly centre → rim → centre.
6. Fast light finger taps, ~2 s.
7. One slow lift, one quick flick off.

Repeat with `--native apply radius` so Pitch Bend carries radius.
