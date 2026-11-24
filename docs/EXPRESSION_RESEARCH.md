# BopPad expression research (firmware 3.0.3, Native Expression Profile D18)

Captures: `~/Documents/AVO BOP/Research/` (`capture-N-*.tsv` + `capture-N-report.md` from
`research/analyze_capture.py`). Times are CoreMIDI packet arrival stamps.

## Capture 1 — 2026-11-24, 504 s, Pitch Bend = pressure

Not a protocol run: A and D each took one note-on and then streamed pressure 7–11 for ~3.5 min without a release
(something resting on them), and the 43 strikes were light (velocity ≤ 26, pressure ≤ 35). What it settles anyway:

| Question | Finding | Evidence |
|---|---|---|
| Frame structure | Per quadrant, all modlines go out together as one frame (pressure, radius, relative radius, PB with the same timestamp), only while the quadrant is touched | 26.5k frames on A |
| Update rate | **~91 Hz: one frame every 11.0 ms** (p95 11.1), independent per quadrant | stream table |
| Pitch Bend resolution | **7 bits, no gain.** LSB always 0; 93% of frames PB = CC×128, the rest one step off (separate rounding of the same 7-bit value) | 46,292 frames |
| Initial radius | Sent once, **just before the note-on** (≤ 20 ms), in every strike: a hit knows where it landed | 43/43 strikes |
| Pressure at the strike | First pressure frame 8–17 ms **after** the note-on (≥ 1 frame): velocity is the only instant dimension of a hit | onset table |
| Relative radius (pad's own) | Unipolar, 0 at the strike, grows with movement; not centred at 64 | B/C 0–4, A to 80 |
| Hold stability | Pressure very steady (std 0.17 LSB, p-p 1–2); radius noisier (p-p 3–6 LSB) | 4 holds ≥ 1 s |
| Release | Pressure falls to 2–5, note-off ~10 ms after the last non-zero frame; sometimes 1–2 frames after the note-off | release table |
| Crosstalk | 12 of 43 strikes followed within 20 ms by a note on another quadrant: to recheck with clean strikes | |

Consequences for the engine:
- Use the CC stream; Pitch Bend modline 6 is free for something else (or off, to cut USB traffic by 20%).
- At 11 ms per frame, smoothing may cost at most about one frame: the 1€ filter (D19) is tuned for a full step in
  ≤ 12 ms and must be re-checked at dt = 11 ms.
- Pressure-dependent hit parameters (DRUM decay) cannot be known at the note-on: either wait one frame (≤ 11 ms,
  audible as flam on fast playing) or start with a velocity-derived value and let pressure take over from the first
  frame. Default: the latter.
- BEND uses the derived signed relative radius (radius − initial radius), not the pad's unipolar one.

Open (needs capture 2 with the protocol in EXPRESSION_PLAN.md): full velocity and pressure range per quadrant,
radius linearity centre → rim, slide speed, roll rate limit (Strike Density), release slope vs lift speed,
crosstalk with clean strikes, quadrant differences.

## Capture 2 — 2026-11-24, 600 s (no playing)

No note-on at all: quadrant A held one resting touch for the whole 10 minutes (left over from capture 1). As an
unplanned static-load test: pressure stayed within 14–16 and radius within 60–63 (no drift), and frames came every
**9.4 ms (106 Hz) with one quadrant touched vs 11.0 ms with two** in capture 1. Tentative: the scan slows with the
number of touched quadrants; to confirm with deliberate playing.
