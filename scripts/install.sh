#!/bin/sh
# Builds and installs AVO BOP + AVO BOP Out into Live's User Library, and creates ~/Documents/AVO BOP (autosave and
# presets; Max's js cannot create folders). The .amxd files are unfrozen: their scripts must stay next to them.
# In Live, delete an already-loaded device and drag it in again to pick up a new build.
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LIB="$HOME/Music/Music Production/Samples/User Library/Presets/MIDI Effects/Max MIDI Effect/AVO BOP"
python3 -W error "$ROOT/m4l/build_device.py" >/dev/null
mkdir -p "$LIB" "$HOME/Documents/AVO BOP/Presets"
cp "$ROOT/m4l/device/AVO BOP.amxd" "$ROOT/m4l/device/AVO BOP Out.amxd" "$ROOT"/m4l/device/avobop_*.js "$LIB/"
[ -e "$HOME/Documents/AVO BOP/Presets/Default.avobop.json" ] || \
    cp "$ROOT/shared/presets/Default.avobop.json" "$HOME/Documents/AVO BOP/Presets/"
echo "installed -> $LIB"
