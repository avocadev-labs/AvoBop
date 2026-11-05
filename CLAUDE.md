# AVO BOP — project notes

BopPad → Analog Rytm MKII / SYNTRX II / D-Thing controller (DEVICE tabs in the M4L device). Phase 1–4 = Max for Live (`m4l/`); phase 5 = the standalone SwiftUI app AVO BOP (`app/`, `app/README.md`).
AVO BOP Link (`link/`, Swift CLI) relays the BopPad's SysEx so the device can read/write its presets (`docs/LINK.md`).

## Commands

| Task | Command |
|---|---|
| All checks (quiet: failures + summaries) | `bash scripts/test.sh` |
| Rebuild the devices only | `python3 -W error m4l/build_device.py` |
| Rebuild the Rytm parameter DB | `python3 -W error tools/build_params.py` |
| Refresh the shared default preset | `node tools/export_default.js` |
| Install into Live's User Library | `sh scripts/install.sh` |
| Render panel previews | `node tests/render_preview.js` → `build/preview-*.png` |
| Build AVO BOP Link + simulated BopPad | `sh link/build.sh` |
| Link end-to-end test (no hardware) | `node link/tests/e2e.js` (after `link/build.sh`) |
| Install AVO BOP Link (LaunchAgent) | `sh scripts/install_link.sh` (`--remove` uninstalls) |
| Build the AVO BOP app (no install) | `sh app/build.sh` → `build/AVO BOP.app` |
| App tests (fixtures, SysEx, rows, device presets, library) | `sh app/test.sh` |
| App check against the real BopPad | `"build/AVO BOP.app/Contents/MacOS/AVO BOP" --probe` |
| App screenshot | `"build/AVO BOP.app/Contents/MacOS/AVO BOP" --snapshot app/docs/screenshot.png` |

## Rules

- Generated files (`m4l/device/*`, `shared/params/rytm_params.json`, `shared/presets/Default.avobop.json`) are committed;
  edit the sources (`m4l/js/*`, `m4l/build_device.py`, `tools/*`) and rerun `scripts/test.sh`.
- `m4l/js/boppad.js` = the BopPad Editor's preset format and SysEx (ES5, no Max calls); never change a byte without
  `docs/BOPPAD_PROTOCOL.md` and `tests/test_boppad.js` agreeing.
- `m4l/js/syntrx.js` = the SYNTRX II target (M4L only, contract `docs/SYNTRX.md`); it is not part of the Swift port.
  Arrays from validated presets: check with `Array.isArray` (the node stubs inject another realm's `Array`).
- `m4l/js/*.js` is ES5 (Max's classic js engine). `core.js` has no Max calls; it is the behaviour reference for the
  Swift port (`app/Sources/Engine`) together with `docs/MAPPING.md` and `shared/fixtures/mapping.json`: change both
  and rerun `scripts/test.sh` and `app/test.sh`.
- Never add a Rytm parameter without a source (manual appendix C or a measurement): `docs/RESEARCH.md`.
- A jsui global function named like an incoming message catches that message (Max dispatch): drawing helpers must not
  be called `text`, `page`, `edit`, … (`editor.js` uses `txt`).
- Generated patchers: background panels last, text fields first in `boxes` (Max draws the first box on top).
