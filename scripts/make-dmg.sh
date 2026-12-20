#!/bin/bash
# Packs build/ShakeDock.app into build/ShakeDock-<version>.dmg (plus a .sha256 file the updater checks).
# Run ./build.sh first. macOS only.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/ShakeDock.app"
[ -d "$APP" ] || { echo "build/ShakeDock.app not found. Run ./build.sh first."; exit 1; }

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
NAME="ShakeDock-$VERSION"
OUT="build/$NAME.dmg"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

cp -R "$APP" "$STAGE/ShakeDock.app"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/How to open.txt" <<TXT
1. Drag ShakeDock onto the Applications folder.
2. Open it from Applications.

If macOS says it can't verify ShakeDock (the app isn't from the App Store):
  - Open System Settings > Privacy & Security, scroll down and click "Open Anyway".
  - Or, in Terminal:  xattr -dr com.apple.quarantine /Applications/ShakeDock.app

You only need to do this once. Later updates install from inside the app (menu bar icon > Check for Updates).
TXT

rm -f "$OUT" "$OUT.sha256"
hdiutil create -volname "ShakeDock" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$OUT" >/dev/null
( cd build && shasum -a 256 "$NAME.dmg" > "$NAME.dmg.sha256" )

echo "Created $OUT"
cat "$OUT.sha256"
