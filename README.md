# AVO BOP

Keith McMillen BopPad to Elektron Analog Rytm MKII performance controller. Each of the BopPad's
four quadrants plays one of the 12 Rytm instruments and turns pad Velocity, Pressure, Radius
and related values into Rytm CC/NRPN messages (four modulation slots per quadrant).

Status: Max for Live devices (`AVO BOP.amxd`, `AVO BOP Out.amxd`) built and tested in Node and
installed in Live 12; not yet played on hardware (`docs/HARDWARE_TESTS.md`). The SwiftUI menu
bar app is not started. `main` is an empty root commit; the work is on branch `boppad-link`.

## Build, test, install

```sh
bash scripts/test.sh     # regenerate devices and run all checks
sh scripts/install.sh    # install into Live's User Library (MIDI Effects > Max MIDI Effect > AVO BOP)
sh link/build.sh         # AVO BOP Link (SysEx relay) + simulated BopPad
node link/tests/e2e.js   # Link end-to-end test, no hardware
sh scripts/install_link.sh   # optional: Link as a LaunchAgent
```

## Requirements

Ableton Live 12 with Max for Live, macOS with Swift toolchain (for Link), Node.js and Python 3,
a BopPad and an Analog Rytm MKII. Setup of the BopPad input profile: `docs/BOPPAD_SETUP.md`;
output modes and playing: see the README on branch `boppad-link`.
