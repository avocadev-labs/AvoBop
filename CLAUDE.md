# CLAUDE.md — AVO BOP

Coding guidelines: @~/private-projects/claude-infra/global/guidelines/max-for-live.md @~/private-projects/claude-infra/global/guidelines/hardware.md @~/private-projects/claude-infra/global/guidelines/swift.md

Keith McMillen BopPad to Elektron Analog Rytm MKII performance controller: each of the BopPad's four quadrants (A-D) plays one of 12 Rytm instruments and maps pad dynamics to Rytm CC/NRPN modulation. Phases 1-4 are Max for Live MIDI Effects (`m4l/`); phase 5 is a SwiftUI menu bar app (not started). `link/` is a Swift CLI (AVO BOP Link) relaying the BopPad's SysEx because Live filters SysEx. Stack: Max for Live (ES5 js + generated patchers), Python/Node build+test tools, Swift CLI.

Team rules come from the global `CLAUDE.md`; this file only adds what is specific to this project.

## Branches (`main` is an empty root commit)

- **`boppad-link`** (3b17e62, has remote) = CURRENT and INSTALLED (2026-11-03): BopPad Editor look, BOPPAD page, FOLLOW PAD, AVO BOP Link. Start from it.
- `dthing-target` (b1f9c12): preset v3 `target` rytm|dthing, `avobop_engine.js`; boppad-link is built on it.
- `worktree-m4l-device` (c01d74a): earlier v2 device (quadrant-based mapping).
- Never played on hardware yet: see `docs/HARDWARE_TESTS.md`.

## Commands (quiet variants — always use these)

| Task | Command |
|---|---|
| All checks (regenerates devices) | `bash scripts/test.sh 2>&1 \| tail -n 40` |
| Rebuild devices only | `python3 -W error m4l/build_device.py` |
| Rebuild Rytm parameter DB | `python3 -W error tools/build_params.py` |
| Refresh shared default preset | `node tools/export_default.js` |
| Install into Live's User Library | `sh scripts/install.sh` |
| Render panel previews | `node tests/render_preview.js` |
| Build Link + simulated BopPad | `sh link/build.sh` |
| Link end-to-end (no hardware) | `node link/tests/e2e.js` |
| Install Link LaunchAgent | `sh scripts/install_link.sh` (`--remove` uninstalls) |

## Architecture (one line)

`m4l/js/core.js` (pure mapping, no Max calls) is the behaviour reference; `m4l/build_device.py` generates the two `.amxd` devices; Link bridges SysEx over OSC (127.0.0.1 47480 in / 47481 out).

## Where things live

```
m4l/           build_device.py, js/ (ES5), device/ (generated)
shared/        params/, presets/, fixtures/ (generated or shared with the Swift port)
tests/         node + python checks, render_preview.js
tools/         build_params.py, export_default.js, link_probe.py
link/          main.swift, build.sh, tests/ (BopPad simulator, e2e.js)
scripts/       test.sh, install.sh, install_link.sh
docs/          BOPPAD_PROTOCOL BOPPAD_SETUP DECISIONS HARDWARE_TESTS LINK MAPPING RESEARCH
```

## Conventions specific to this project

- Generated files (`m4l/device/*`, `shared/params/rytm_params.json`, `shared/presets/Default.avobop.json`) are committed; edit sources and rerun `scripts/test.sh`.
- `m4l/js/boppad.js` (BopPad preset format + SysEx, ES5): never change a byte without `docs/BOPPAD_PROTOCOL.md` and `tests/test_boppad.js` agreeing.
- `m4l/js/*.js` is ES5 (Max classic js); never add a Rytm parameter without a source (manual appendix C or a measurement).
- Generated patchers: background panels last, text fields first in `boxes` (Max draws the first box on top).

## Workflow

- Decisions: `docs/DECISIONS.md`. CI (`.github/workflows/ci.yml`) runs test.sh, link build and e2e. Review feedback: `/resolve-review`.

## Gotchas

- A jsui global function named like an incoming message ("text", "page", "edit") swallows it; drawing helpers use other names (`txt`).
- Live sends a track on ONE channel: DIRECT mode CCs hit the Rytm's active track; SPLIT uses AVO BOP Out helpers per channel.
- Rytm notes 0-11 trigger tracks 1-12, 12-59 play the active track chromatically (manual 8.6). Quadrant order A-D clockwise from top-left is an ASSUMPTION (`QUAD_ANGLES`).
- `scripts/install_link.sh` was denied by the permission classifier: the user runs it. Live filters SysEx, hence Link.
