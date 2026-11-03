# BopPad Editor SysEx protocol (reverse-engineered)

Source: the extracted `app.asar` of `BopPad Editor.app` — `bundle.js` (BopPad Editor 1.1.x, firmware 3.0.x), `index.html`, `style.css`,
`firmware/currentVersionOffline.json`. Byte offsets below are offsets into `bundle.js`.
Template values: `shared/fixtures/boppad_template.tsv` (all 448 fields: index, name, default). Implemented and
checked against the editor's own bytes in `m4l/js/boppad.js` / `tests/test_boppad.js`.

Confidence legend: **CODE** = read directly from the code; **INFERRED** = deduced, not proven on hardware.

---

## 0. Constants (offset ~459960) — CODE

```js
q = 7                       // group size of the 7-in-8 packing
M = 240 /*F0*/, L = 247 /*F7*/
j = 1                       // first byte after the header on every editor-built command
N = 161 /*0xA1*/            // first *encoded* byte of every packed payload
B = {manufacturer_id1:0, manufacturer_id2:1, manufacturer_id3:95, manufacturer_id4:122, product:117, format:0}
// => header F0 00 01 5F 7A 75 00
z = Object.keys(I)          // I = default-preset template (448 keys); field index = position in z
```

Fixed (unpacked) messages, `ue` at offset ~480540:

| name | bytes | meaning |
|---|---|---|
| `pP` | `F0 7E 7F 06 01 F7` | Universal identity request |
| `mq` | `F0 00 01 5F 7A 75 00 01 33 05 F7` | request presets (edit buffer + 4 stored) |
| `mF` | `F0 00 01 5F 7A 75 00 01 56 05 F7` | request the 4 user curve tables |

## 1. Outgoing messages — CODE

Every packed command = raw header `F0 00 01 5F 7A 75 00`, raw `01 <cmd> <sub>`, then a packed
payload that always starts with `A1`, then zero-pad to a full 7-byte group, then raw `F7`.

| cmd sub | purpose | packed payload (before packing) | total length |
|---|---|---|---|
| `22 20` | full preset (edit buffer or store) | `A1, cntHi, cntLo, field[0..447], checksum` | **531** |
| `22 21` | live single-field edit | `A1, 01, idxHi, idxLo, value` | **19** |
| `43 00` | modline solo mask | `A1, flag[0..23]` | **43** |
| `55 00` | write one user curve table | `A1, 00, 80 (len 128), tableNum 1..4, v[0..127], checksum` | **163** |
| `33 05` | request presets (unpacked, see table above) | — | 11 |
| `56 05` | request user tables (unpacked) | — | 11 |

There is **no** separate "store/save to flash", "select program" or device-settings command.
Storing is the same `22 20` message with field 0 (`preset_num`) set to the destination slot.

### 1a. Full preset `01 22 20` (`midi_sendSysex`, offset ~493300)
```js
t = Object.assign({}, getCurrent(compare), {preset_num: +e.preset_num}); t = omit(t, "name");
r = Object.assign({}, I, t);           // key order = template order (448 keys)
keys = Object.keys(r); hi = keys.length >> 8; lo = keys.length & 255;   // 448 -> 01 C0
chunk_init(); writer(F0, 00 01 5F 7A 75 00); writer(01, 34, 32);
[0xA1, hi, lo].forEach(encodedWrite);
keys.forEach(k => { n = k.includes("presetName") && typeof r[k]=="string" ? (r[k].charCodeAt()||0) : r[k];
                    encodedWrite(n); sum = (sum + n) & 255; });
encodedWrite(sum); flush(); push(F7);
```
Callers:
- **SEND TO BOPPAD** (`#sendpreset`, offset ~564100): `preset_num = active .preset-num button value (1..4)`,
  then immediately `requestDevicePresets()` (sends `01 33 05`) to refresh the device list.
- Selecting a preset in `#preset_sel`: sends with `preset_num: 0` (edit buffer = audition, not stored).
- Startup/import/delete/revert: `preset_num` defaults to 0 (edit buffer). Revert sends the original copy.

Default template encoded with `preset_num=1` starts:
`F0 00 01 5F 7A 75 00 01 22 20 21 01 40 01 03 00 00 05 10 7F 7F 32 7F 01 7F 56 …` and ends `… 08 F7`.

### 1b. Live edit `01 22 21` (offset ~494050) — see section 5.

### 1c. Solo `01 43 00` (`setSolo`, offset ~494700)
24 flags, index = `6*quadIndex(A=0..D=3) + (modline-1)`. Toggled entry flips 0/1.
If **any** flag is 1 the mask is sent as-is (1 = soloed/audible); if none, **all 24 are sent as 1**
(i.e. "everything audible"). `resetSolo()` un-toggles on preset change.

### 1d. User table write `01 55 00` (offset ~507900)
`A1, 0, 128, tableNum(1..4), 128 values (0..127), checksum = sum(values)&255` (table number NOT in the sum).
After sending, the editor re-requests tables with `01 56 05`.

### 1e. Identity
`F0 7E 7F 06 01 F7`. Reply is 19 bytes; firmware version = `reply[15].reply[16].reply[17]`
(`versionBytes:[15,16,17]`). In the firmware updater `reply[9]` non-zero = bootloader/error (`modeByte:9`).

## 2. Incoming replies (`onMIDIMessage`, offset ~491100) — CODE (layout of header-less reply: INFERRED from lengths)

Dispatch is **by total message length only**:

| length | meaning | handler |
|---|---|---|
| 522 | preset dump, firmware 3.x (448 fields) | `Pe` |
| 506 | preset dump, firmware 2.x (432 fields, no presetName) | `Pe` |
| 154 | one user curve table | inline parser |
| 19 | identity reply | version parse |
| other | normal MIDI → "Live Value" reporter boxes (and MIDI-thru) | |

**Replies carry no manufacturer header and no `A1` marker**: the parser feeds every byte after `F0`
straight into the 8-byte unpacker. Lengths confirm it: 522 = F0 + 65×8 + F7; 506 = F0 + 63×8 + F7;
154 = F0 + 19×8 + F7 (a 9-byte header would break the multiple-of-8).

Preset reply, decoded bytes: `[d0, d1, field[0] (=preset_num), field[1], … field[447], checksum?, pad…]`.
`Pe` skips decoded bytes 1–2 (`v<3`), maps decoded byte `v-3` → field name `Ce[v-3]`, ignores the rest
(checksum not verified). d0/d1 are presumably count hi/lo (01 C0) — INFERRED (never read).
`e[3]` (raw byte 3 = low 7 bits of preset_num) is used only for a log line.

Sign handling: decoded bytes are **int8** (`>127 → -256`), except any field whose name contains `gain`
(quadrant gain, modline gain_msb/lsb) is re-adjusted to uint8 (`+256` if negative).

Order after `01 33 05`: the device sends **5** dumps; a counter `Fe` treats the 1st as the edit buffer
(not listed), the next 4 are stored presets; when 4 are collected → `devicepresetsready`.
Device preset name = chars of `presetName[*]` with NULs removed, else `"on device <preset_num>"`.

User-table reply (154): decoded `[lenHi, lenLo (=128), tableNum, v0..v127, …]`; table valid if len==128.

## 3. 7-in-8 packing — CODE (offsets 460473–460700 and 504449)

Seven data bytes are sent first (low 7 bits each), **then** one byte holding their MSBs:
bit *k* of the 8th byte = MSB of data byte *k* (k = 0..6, LSB-first). The packer runs over the payload
only (header and `01 cmd sub` are raw). Partial groups are zero-padded (`midi_sx_flush`).

```js
// encoder (verbatim, de-minified)
var D = 0, R = 0;                       // MSB accumulator, count in group
function chunk_init() { D = R = 0; }
function encodedWrite(w, t) {
  D = (D | (128 & t)) >> 1;             // after 7 writes: bit k = MSB of k-th byte
  w.add(127 & t);
  if (++R == 7) { R = 0; w.add(D); }
}
function midi_sx_flush(w) { while (R) encodedWrite(w, 0); }

// decoder (verbatim): p = 8-byte group buffer
function byteDecode(e) {
  p[Te++] = e;
  if (Te == 8) {
    for (var t = 0; t < 7; t++)
      if (p[7] & (1 << t)) { p[t] += 128; if (p[t] > 127) p[t] -= 256; }  // signed int8
    Te = 0; return 1;                   // p[0..6] now valid
  }
}
```
Negative values are written as two's complement bytes (`-1` → `7F` + MSB set).

## 4. Preset struct — CODE

448 **one-byte** fields (int8 unless noted), in this order. "Field index" = position in the struct
(= `z.indexOf(name)`, used by the 0x21 edit). In the outgoing decoded stream add 3 (A1,cntHi,cntLo);
in the incoming decoded stream add 2. Quadrant base = `16 + 104*q` (A=0,B=1,C=2,D=3);
modline base = `quadBase + 32 + 12*(m-1)` (m=1..6). Full list with defaults: `shared/fixtures/boppad_template.tsv`.

### Global (0–15)
| idx | name | default | meaning / UI |
|---|---|---|---|
| 0 | preset_num | 1 | 0 = edit buffer, 1–4 = stored slot (destination) |
| 1–3 | firmware_v_major/minor/patch | 3,0,0 | preset format version; editor upgrades older presets |
| 4 | sensitivity_global | 16 | Prefs "Global Sensitivity" slider 1–100, reset → 16 |
| 5 | multitouch_enable | -1 | Prefs toggle: -1 off, 1 on |
| 6 | **unison** | -1 | Device Settings "Unison Mode": -1 off, else 0–3 = source quadrant A–D (the active one when enabled) |
| 7 | crosstalk | 50 | "Crosstalk Cancellation": -1 off, 50 on (`data-on-values="50,"`) |
| 8 | expander | -1 | "MIDI Expander Mode": -1/1 |
| 9 | change_filter | 1 | "Unique Message Values": -1/1 (was reservedBytes[0] before fw 2.1) |
| 10–15 | reservedBytes[1..6] | -1 | |

"All Quadrant Mode" is **editor-only** (`body[data-allmode]`): every edit is replicated to the other
3 quadrants as separate 0x21 messages. Nothing stored on the device.

### Per quadrant (+0 … +103 from quadBase)
| rel | name | default (A) | meaning |
|---|---|---|---|
| +0 | on_amp | 6 | sensitivity-derived: `26 - 2*s` |
| +1 | off_amp | 4 | sensitivity-derived: `14 - s`; UI sensitivity `s = 14 - off_amp` (1..10) |
| +2 | on_length | 0 | not in UI |
| +3 | off_length | 10 | not in UI |
| +4 | delta_amp | A:6, B–D:8 | live edit sets `2*off_amp` (template quirk: A differs) |
| +5 | delta_depth | 4 | not in UI |
| +6 | **debounce_refill** | 11 | UI "Strike Density" (table below) |
| +7 | suppress_refill | 5 | not in UI |
| +8 | gain | 100 | **uint8**, UI gain ×100 (0.25–1.75 step 0.05 → 25–175) |
| +9 | channel | A0,B1,C2,D3 | 0–15 (UI 1–16) |
| +10 | bank_select | -1 | -1 off, 0–127 |
| +11 | program_change | -1 | -1 off, 0–127 |
| +12 | full_vol_change | -1 | toggle -1 / 1 |
| +13 | velocity_override | -1 | toggle -1 / 1 |
| +14…+25 | reservedBytes[0..11] | -1 | |
| +26…+31 | note_1 … note_6 | -1 | -1 off, 0–127 |
| +32…+103 | modline 1…6 (12 bytes each) | | |

### Per modline (+0 … +11 from modline base)
| rel | name | default | meaning |
|---|---|---|---|
| +0 | message_type | m1: -5, m2–6: -1 | table below |
| +1 | gain_msb | 0 | uint8, `(gain*100)>>8 & 255` |
| +2 | gain_lsb | 100 | uint8, `(gain*100) & 255`; gain UI 0.10–1.75 → 10–175 |
| +3 | max | 127 | 0/1–127 |
| +4 | min | 1 | 0/1–127 (template 1; UI new/removed modline resets to 0) |
| +5 | offset | 0 | 0–127 |
| +6 | source | -1 | table below; **odd = inverted** (source+1) |
| +7 | table | 0 | curve index (table below) |
| +8…+11 | reservedModBytes[0..3] | -1 | |

Note: `max` precedes `min` in memory. Modline 2–6 "exists" in the UI iff message_type != -1.
Modline 1 is the fixed "Note" line (message_type -5, shown as text "Note").

### Preset name (432–447)
`presetName[0..15]`: ASCII char codes, 0 = unused. Max 16 chars. (Absent on fw < 3.0.)

### Enumerations
Strike Density (`debounce_refill`): `2` Extreme · `11` High (default) · `15` Medium · `30` Low.

Message type: `-5` Note (modline 1 only) · `-1` Off · `-4` Pitch Bend (E0) · `-2` Channel Pressure (D0) ·
`-3` Poly Aftertouch (A0) · `0..127` = CC number (UI "CC" + number field).

Source: `-1` Off · `0` Velocity · `2` Pressure · `4` Initial Radius · `6` Radius · `8` Radius (rel);
Invert Source adds 1 (1,3,5,7,9).

Curve (`table`): `0` Linear · `1` Logarithmic · `2` Exponential · `3` Light · `4` Medium · `5` Hard ·
`6` Dynamic · `7..10` User Table 1..4.

Toggles: `-1` = Disabled, any other value = Enabled (editor writes 1, crosstalk 50, unison 0–3).

## 5. Live edit `01 22 21` — CODE

```js
idx = z.indexOf(fieldName);            // 0..447, struct index (preset_num = 0)
// packed payload: A1, 01, idx>>8, idx&255, value(int8)   -> 5 bytes + 2 pad + MSB byte
F0 00 01 5F 7A 75 00 01 22 21 [8 packed bytes] F7      // 19 bytes
```
Example, quadrant B note 1 (idx 146) = 36: `F0 00 01 5F 7A 75 00 01 22 21 21 01 00 12 24 00 00 09 F7`.
No checksum. The `01` is presumably a field count (always 1) — INFERRED.

UI → field value transforms done before sending (`updatePreset`, offset ~501320):
- `*_channel`: UI − 1.
- `quadrant_x_gain`: `~~(100*ui)`.
- modline gain: two messages, `gain_lsb = (ui*100)&255`, `gain_msb = (ui*100)>>8&255`.
- `quadrant_x_sensitivity` (virtual): three messages `on_amp=26-2s`, `off_amp=14-s`, `delta_amp=2*(14-s)`.
- `modline_n_cc_number` → written to `modline_n_message_type` (CC number); choosing "cc" sends the number field.
- invert source: `source ± 1`.
- unison toggle: `unison = quadIndex` or -1.

## 6. Checksum — CODE
Full preset: `sum = (sum + value) & 255` over the 448 field values (signed values; `&255` makes it equal to
the uint8 sum), written as the last packed byte before padding. Header, `A1`, count bytes not included.
User table: sum of the 128 values only. Live edit and solo: none. The editor **does not verify** the
checksum on received dumps.

## 7. Default template (offset 444626, `I`) — CODE
See `shared/fixtures/boppad_template.tsv` for all 448 values. Summary:
globals `1,3,0,0,16,-1,-1,50,-1,1, -1×6`; each quadrant
`on 6, off 4, on_len 0, off_len 10, delta_amp 6(A)/8, delta_depth 4, debounce 11, suppress 5, gain 100,
channel q, bank -1, pc -1, fvc -1, vo -1, reserved -1×12, notes -1×6`; modlines
`type (-5|-1), gain 0/100, max 127, min 1, offset 0, source -1, table 0, reserved -1×4`; name 16×0.
Checksum of the template with preset_num=1 = 0xFA.

INFERRED: the template has every note and modline-1 source Off, so it plays nothing. A useful
from-scratch preset should set notes and `modline_1_source = 0` (Velocity). Factory presets are
downloaded at runtime from files.keithmcmillen.com (`factoryPresets.json`), not bundled. Set
firmware_v_* to the device version (3.0.1 current).

## 8. UI layout (index.html; jQuery + lodash templates, no React) — CODE
- `header.row`
  - `#presets.col-xs-9`: `.presets` (label "presets", `select#preset_sel` with optgroups factory/user/device),
    `.button-group.destinations` ("Destination", `button.preset-num` value 1–4, one `.active`),
    `button#sendpreset` ("Send to BopPad"); `.presets.user` (save / save as / revert / delete,
    `.preset-name-form` 16-char input).
  - `#logo.col-xs-3`: `h1` "BopPad", `.status-bar`, `#boppad` SVG with clickable quadrants.
- `#editor.row`
  - `.quadrants-header h2` "Quadrants" (→ "All Quadrants" in all-mode).
  - `#quadrants .quadrant-selection`: 4 × `.quadrant-notes[data-quadrant=A..D]` → `h3` letter (UNISON),
    `.quad-note-group` with 6 × `.note-selection` (`input#quadrant_x_note_n` −1..127 + `span.note` "off"/"C3"),
    `.unison-cover`. `.quadrant-actions`: Copy / Paste / Clear / Clear All.
  - `.quadrant-voices` grid (`.feature-group` rows, `.feature-wrap[data-quadrant]` only active shown):
    MIDI Channel | Bank Select; Program Change | Strike Density; Sensitivity (1–10) | Gain;
    (wide) Full Volume Change | Velocity Override toggles.
  - `#keyboard`: SVG 128-key keyboard (`rect.key[data-key]`), "Keyboard (show/hide)".
  - `#modline`: `.modline-labels` = Message Type · Source · Invert Source · Gain · Offset · Curve · Min ·
    Max · Solo · Live Value; 4 × `.modline-sets[data-quadrant]`, each `.modline[data-modcount]`
    (first = `.master.default` "Note"), `.create-remove` + / − buttons (max 6).
  - `#global_settings` "Device Settings": Unison Mode toggle, All Quadrant Mode toggle,
    Preferences button, User Tables button.
- Modals: `#prefs` (versions, Global Sensitivity slider, Multitouch, Crosstalk Cancellation,
  MIDI Expander Mode, Unique Message Values, Export, Tooltips, MIDI Thru select, Firmware update),
  `#usercurves` (128-bar multislider, table buttons, save/reset curve).

## 9. Colours (style.css app section) — CODE
| use | hex |
|---|---|
| window / body bg, unison cover | `#2d2d2d` |
| `#editor` border | `#595959` |
| presets panel, status bar, name form | `#646464` |
| `#boppad::before` | `#4f4f4f` |
| note cell bg | `#4a4a4a` (border `#fff`, off text `#666`) |
| idle note group | `#ebebec` |
| modal bg | `#333` |
| dashed dividers | `#666` / `#fff` |
| active toggle bg | `#111`; send/destination active `#4682b4`; hover `#999` |
| text | `#fff`; default select text `#9a6aad` |
| beta / bootloader warning | `#fed232` |
| **Quadrant A** (blue) | `#00adef` |
| **Quadrant B** (purple accent) | `#9a6aad` |
| **Quadrant C** (magenta) | `#ec008c` |
| **Quadrant D** (orange) | `#f1592a` |
Quadrant colour drives active buttons, input borders, select text, note group bg, keyboard keys,
and the `::after` bars of `.quadrant-voices` / `.modline-sets`. Font: Lato Light (`fonts/Lato-Light.ttf`).
