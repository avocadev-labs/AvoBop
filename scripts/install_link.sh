#!/bin/sh
# Installs AVO BOP Link as a per-user LaunchAgent (com.avobop.link): always running, restarted if it quits, so the
# device's BOPPAD page can reach the BopPad whenever Live is open. Remove with: sh scripts/install_link.sh --remove
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LABEL=com.avobop.link
DIR="$HOME/Library/Application Support/AVO BOP"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
if [ "$1" = "--remove" ]; then
    rm -f "$PLIST" "$DIR/avobop-link"
    echo "removed $LABEL"
    exit 0
fi
sh "$ROOT/link/build.sh" >/dev/null
mkdir -p "$DIR" "$HOME/Library/LaunchAgents"
cp "$ROOT/build/avobop-link" "$DIR/avobop-link"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL</string>
    <key>ProgramArguments</key><array><string>$DIR/avobop-link</string></array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>ProcessType</key><string>Interactive</string>
    <key>StandardErrorPath</key><string>$DIR/avobop-link.log</string>
</dict>
</plist>
EOF
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "installed $LABEL -> $DIR/avobop-link"
