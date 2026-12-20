# ShakeDock

Shake your mouse left-right and a **radial menu** opens around your cursor.
Flick toward an item to pick it (or click it). The centre shows your current Apple Music
album art; click the centre to play/pause. Song and artist show underneath.
Items marked with a small arrow open a second ring; click the centre to go back.

## What's inside
- **Radial menu**: shake, flick to choose. Centre = Apple Music art; click it to play/pause.
  A progress ring around the menu shows the Pomodoro and/or the song.
- **Type to search** in the ring: actions, apps, files, Apple Music songs, maths and time zones.
- **Calculator** window with scientific keys (also a ring item).
- **Shapes**: hold the draw keys (default Control+Option) and draw a circle, check, triangle, Z, L or V (or your own).
- **Keys as mouse**, multiple rings, hotkeys, the Recent Downloads ring, and a tray with conversions.
- **Auto clicker**: left, right or middle click, double-click, or hold, every few seconds, in whichever app is in front (Settings -> Auto Clicker, or Tools -> Auto Clicker in the ring).

## Install
1. Unzip, then right-click `install.command` -> Open (first time only).
   Or: `cd ~/Downloads/ShakeDock && bash install.command`
2. Re-run it to update. `uninstall.command` removes everything.

## Permissions
- **Accessibility**: keystroke items, pasting from clipboard history, reading selected text, Force Quit, and the shape/keys features.
  The build signs the app with a local certificate, so macOS keeps this permission across updates.
- **Input Monitoring**: only for "Keys as mouse".
- **Automation**: allow ShakeDock to control Music, System Events, Finder and Notes when asked.
- **Downloads folder**: only for the Recent Downloads ring.

Needs macOS 13 or later. Builds with Xcode 15 / Swift 5.9 or newer (or matching Command Line Tools).
`build.sh` makes a universal (Apple silicon + Intel) app when it can.

## Download and updates
Download the latest DMG from the repository's Releases page. ShakeDock then updates itself (menu bar icon > Check for Updates). To publish a new version, see `RELEASING.md`.

## Changes in this revision
- The auto clicker's default hotkey is now **⌃⌥⇧C** (it used to clash with the ⌃⌥ draw keys). Esc always stops it.
- "Read selection by copying" is **off by default**; turn it on in Settings if an app needs it.
- Running terminal commands from the search box has been removed.
- Quit, Force Quit, Empty Trash and Clear Clipboard must be clicked; flicking past them doesn't trigger them.
- Hotkeys follow your keyboard layout, and a hotkey another app already owns shows a message.
- Search refreshes its app list, and only typing `play ` can launch Music.
- The "ShakeDock Queue" playlist in Music is rebuilt each time you queue an album or artist, capped at 300 tracks.
- Shape strictness defaults to 75% for new installs.
- `uninstall.command` also removes the local signing certificate.

## Removed
Terminal commands in search, screen recording, Activity Monitor shortcut, per-app rings, clipboard and image history, Switch App and Upcoming Events (Calendar).

## Known limitations
- Typing with an input method (Chinese, Japanese, Korean) in the search box isn't supported yet.
- Converting a GIF produces a single frame.
- The idle mouse check still polls about 12 times a second.
- There are no automated tests yet; CI only checks that the project builds.
