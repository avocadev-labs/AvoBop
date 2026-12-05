# AVO BOP

Performance controller that maps a Keith McMillen BopPad (four quadrants A–D) to an Elektron Analog Rytm MKII,
SYNTRX II or D-Thing: triggers plus pad dynamics (velocity, pressure, radius) turned into CC/NRPN modulation.
It ships as two Max for Live MIDI Effects (`m4l/`), the standalone SwiftUI app AVO BOP (`app/`) and the SysEx relay AVO BOP Link (`link/`).

## Branches

`main` is an empty root commit. Work happens on a linear chain of feature branches; build on the newest one
(`git log --oneline --all --graph`), currently `expression-lab`.

## Commands (all print only failures and one summary line per suite)

| Task | Command |
|---|---|
| Regenerate + all M4L/node/python checks | `bash scripts/test.sh` (`CI=1` also fails on uncommitted generated files) |
| Rebuild the M4L devices only | `python3 -W error m4l/build_device.py` |
| Rebuild the Rytm parameter DB | `python3 -W error tools/build_params.py` |
| Refresh the shared default preset | `node tools/export_default.js` |
| Install the devices into Live's User Library | `sh scripts/install.sh` |
| Render panel previews to `build/preview-*.png` | `node tests/render_preview.js` |
| Build Link + simulated BopPad | `sh link/build.sh` |
| Link end-to-end (no hardware, after build) | `node link/tests/e2e.js` |
| Install / remove Link LaunchAgent | `sh scripts/install_link.sh` / `--remove` |
| App tests (plain swiftc, no XCTest) | `sh app/test.sh` |
| Build the app (no install) | `sh app/build.sh` (`--debug`) → `build/AVO BOP.app` |
| App headless modes | `"build/AVO BOP.app/Contents/MacOS/AVO BOP" --probe` · `--snapshot <png> [playing\|trigger]` · `--selftest <dir>` · `--native backup\|apply\|restore\|capture` |
| Analyse a `--native capture` | `python3 -I research/analyze_capture.py <capture.tsv> [--pb radius]` |

CI (`.github/workflows/ci.yml`): `scripts/test.sh` on Ubuntu; `link/build.sh` + e2e and `app/test.sh` + `app/build.sh` on macOS.

## Structure

```
m4l/        build_device.py (generates device/*.amxd), js/ (ES5: core, boppad, syntrx, editor, panels, route)
app/        build.sh, test.sh, sdk.sh, Sources/{App,UI,Engine,Expression,BopPad,MIDI,Link,Mapping,Model,Sound}, tests/
link/       main.swift (Swift CLI), tests/ (boppad_sim.swift, e2e.js)
shared/     params/ (generated DBs), presets/Default.avobop.json, fixtures/ (contract for the Swift port)
tests/      node + python checks for m4l/ and tools/
tools/      build_params.py, export_default.js, link_probe.py
research/   capture analysis
docs/       DECISIONS (D1–D19), MAPPING, BOPPAD_PROTOCOL, LINK, SYNTRX, RESEARCH, HARDWARE_TESTS, EXPRESSION_*
```

## Conventions

- Generated files (`m4l/device/*`, `shared/params/*.json`, `shared/presets/Default.avobop.json`) are committed:
  edit the sources and rerun `scripts/test.sh`, then commit what it regenerates.
- `m4l/js/core.js` has no Max calls and is the behaviour reference. Together with `docs/MAPPING.md` and
  `shared/fixtures/mapping.json` it defines `app/Sources/Engine`, so a change goes into both, then run `scripts/test.sh` and `app/test.sh`.
- `m4l/js/*.js` is ES5 (Max classic js; `tests/check_es5.js` enforces it). `syntrx.js` is M4L only, not ported.
- `m4l/js/boppad.js` (BopPad preset format + SysEx): never change a byte unless `docs/BOPPAD_PROTOCOL.md` and `tests/test_boppad.js` agree.
- Never add a Rytm parameter without a source (manual appendix C or a measurement): `docs/RESEARCH.md`.
- Design choices get a numbered entry in `docs/DECISIONS.md`, and code cites it (e.g. `D16` in `PressureRoll.swift`).
- Swift: `///` doc comments that explain why, no packages; builds use swiftc via `app/sdk.sh` (SwiftPM is broken here).
- jsui: a global function named like an incoming message (`text`, `page`, `edit`) swallows it, so use other names (`txt`).
- Generated patchers: background panels go last and text fields first in `boxes` (Max draws the first box on top).
- Not yet played into a Rytm (devices or app): see `docs/HARDWARE_TESTS.md` and `app/README.md`.
