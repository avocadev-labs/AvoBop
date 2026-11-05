# m4l

`build_device.py` generates everything in `device/` (committed, never edited by hand):

| Source | Generated | Role |
|---|---|---|
| `js/core.js` | prefix of the two scripts below, with `rytm_params.json` as `RYTM_DB` | the mapping engine (pure, ES5) |
| `js/boppad.js` | appended to core.js in the panel and editor scripts | BopPad preset format + SysEx, the BopPad Editor's palette |
| `js/syntrx.js` | appended after boppad.js in the panel and editor scripts | SYNTRX II target: presets, factory presets, envelope / slew / return processors, axis mix (docs/SYNTRX.md) |
| `js/panel.js` | `device/avobop_panel.js` | device face (jsui) + state owner: MIDI in → core → out, Live params, files |
| `js/editor.js` | `device/avobop_editor.js` | floating editor window (jsui), a view that sends `edit <path> <json>` |
| `js/route.js` | `device/avobop_route.js` | read-only MIDI From / MIDI To observer (LiveAPI) |
| `js/out_panel.js` | `device/avobop_out_panel.js` | face of the SPLIT helper |
| `build_device.py` | `device/AVO BOP.amxd`, `device/AVO BOP Out.amxd` (+ `.maxpat` twins) | patchers; signal paths in its docstring |

The devices are unfrozen: the scripts must sit next to the `.amxd` files (`scripts/install.sh` copies all of them).
