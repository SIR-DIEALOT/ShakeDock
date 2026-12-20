#!/bin/bash
# Double-click to build, install to /Applications and launch ShakeDock.
cd "$(dirname "$0")"
xattr -dr com.apple.quarantine . 2>/dev/null

pause() { echo; read -n 1 -s -r -p "Press any key to close..."; }

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Installing Apple's Command Line Tools (a one-time ~1-2 GB download)."
  echo "Click Install in the popup, wait for it to finish, then run this again."
  xcode-select --install
  pause; exit 1
fi

echo "Building ShakeDock..."
if ! ./build.sh; then
  echo; echo "Build failed. Copy the error above and send it to Claude."
  pause; exit 1
fi

pkill -x ShakeDock 2>/dev/null
rm -rf /Applications/ShakeDock.app
if ! cp -R build/ShakeDock.app /Applications/; then
  echo; echo "Couldn't copy ShakeDock into /Applications (check permissions) and the old copy was removed."
  echo "You can drag build/ShakeDock.app there yourself."
  pause; exit 1
fi
xattr -dr com.apple.quarantine /Applications/ShakeDock.app 2>/dev/null
touch /Applications/ShakeDock.app      # makes macOS pick up the new icon
# Permissions. With a stable signing certificate, macOS keeps them across updates, so nothing is reset.
# They are cleared only when the way the app is signed changes (the old entries stop working then),
# or on every update if the build had to be signed ad hoc (each ad-hoc build looks like a new app to macOS).
MODE="$(cat build/SIGNING 2>/dev/null || echo adhoc)"
STATE_DIR="$HOME/Library/Application Support/ShakeDock"
STATE_FILE="$STATE_DIR/signing-mode"
mkdir -p "$STATE_DIR"
LAST="$(cat "$STATE_FILE" 2>/dev/null || echo none)"
if [ "$MODE" != "$LAST" ]; then
  tccutil reset All com.shakedock.app >/dev/null 2>&1
elif [ "$MODE" = "adhoc" ]; then
  tccutil reset Accessibility com.shakedock.app >/dev/null 2>&1
fi
echo "$MODE" > "$STATE_FILE"

open /Applications/ShakeDock.app
echo
echo "Installed and running. Look for the hand icon in the menu bar."
echo "If macOS asks for Accessibility access, allow it (needed for keystroke items, pasting from clipboard history, reading selected text, keys-as-mouse and the auto clicker)."
if [ "$MODE" = "identity" ]; then
  echo "ShakeDock is signed with a stable local certificate, so your permissions stay in place when you update."
else
  echo "This build was signed ad hoc, so macOS will ask for Accessibility again after each update."
fi
echo "In the app's Settings you can turn on Launch at login."
pause
