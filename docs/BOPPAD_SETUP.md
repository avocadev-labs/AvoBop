# BopPad preset for AVO BOP's default input profile

Make this in the **BopPad Editor** (it writes the pad; AVO BOP never does). Store it on a slot you don't need.

Per quadrant (A–D), channels 1–4 as in the editor's template (any channels work; AVO BOP listens to all by default):

| Modline | Source | Message | Notes |
|---|---|---|---|
| 1 (note) | Velocity | Note (any note number) | AVO BOP replaces the note; the number only tells quadrants apart |
| 2 | Pressure | CC 20 | |
| 3 | Radius | CC 21 | |
| 4 | Initial Radius | CC 22 | optional: AVO BOP derives it from Radius at the hit |
| 5 | Radius (rel) | CC 23 | optional: AVO BOP derives it from Radius |

Leave gain 1.0, offset 0, min 1 / max 127, curve Linear on the pad and shape in AVO BOP instead, so the same
preset serves every mapping. Bank select / program change: off (AVO BOP drops them anyway).

Other profiles: editor › INPUT sets, per source, CC n / channel pressure / poly aftertouch / pitch bend / none.
