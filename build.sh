#!/bin/bash
# Builds Eave.app into ./build. Usage: ./build.sh        (build only)
#                                      ./build.sh run    (build and launch)
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/Eave"

APP="build/Eave.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Eave"
cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"

echo "Built $APP"
if [[ "${1:-}" == "run" ]]; then
    pkill -x Eave 2>/dev/null || true
    open "$APP"
fi
