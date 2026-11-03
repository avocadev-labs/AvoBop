# BopPad preset for AVO BOP's default input profile

Quickest: with AVO BOP Link running, editor › BOPPAD › **MATCH PAD TO AVO** writes exactly this into the pad's edit
buffer; **SEND TO BOPPAD** stores it (`docs/LINK.md`). By hand: make it in the BopPad Editor or on the BOPPAD page and
store it on a slot you don't need.

Give **each quadrant its own MIDI channel** — A–D = 1–4, the editor's template and AVO BOP's default. AVO BOP tells the
quadrants apart by channel (editor › INPUT if you use others; a note filter there separates quadrants sharing one).
Per quadrant:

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
