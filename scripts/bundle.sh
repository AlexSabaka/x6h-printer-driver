#!/bin/sh
# Assemble x6h.app from the SwiftPM build (no Xcode needed). Usage: scripts/bundle.sh [--open]
set -eu
cd "$(dirname "$0")/.."
swift build -c release --product x6h-gui
APP=.build/x6h.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/x6h-gui "$APP/Contents/MacOS/x6h-gui"
cp Sources/x6h-gui/Resources/Info.plist "$APP/Contents/Info.plist"
echo -n "APPL????" > "$APP/Contents/PkgInfo"
codesign --force --sign - --deep "$APP" >/dev/null 2>&1
echo "built $APP"
[ "${1:-}" = "--open" ] && open "$APP" || true
