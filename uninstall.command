#!/bin/bash
# Removes ShakeDock, its saved settings, its temporary files and its permissions.
pkill -x ShakeDock 2>/dev/null
rm -rf /Applications/ShakeDock.app \
       "$HOME/Library/Application Support/ShakeDock" \
       "$HOME/Library/Caches/com.shakedock.app" \
       "$HOME/Library/HTTPStorages/com.shakedock.app" \
       "$HOME/Library/Saved Application State/com.shakedock.app.savedState"
defaults delete com.shakedock.app 2>/dev/null          # saved settings, rings and shapes
rm -f "$HOME/Library/Preferences/com.shakedock.app.plist"
osascript -e 'tell application "System Events" to delete (every login item whose name is "ShakeDock")' >/dev/null 2>&1
# the local signing certificate made by build.sh
while security delete-identity -c "ShakeDock Local Signing" >/dev/null 2>&1; do :; done
security delete-certificate -c "ShakeDock Local Signing" >/dev/null 2>&1
tccutil reset All com.shakedock.app >/dev/null 2>&1    # permissions
echo "ShakeDock removed."
read -n 1 -s -r -p "Press any key to close..."
