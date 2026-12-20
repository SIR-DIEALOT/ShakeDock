# Releasing ShakeDock

## One-time setup
1. Put this project in a GitHub repository (public is simplest: the in-app updater reads its releases without a login).
2. On a Mac, run `scripts/make-signing-cert.sh`. Add the two secrets it prints (`SIGNING_P12_BASE64`, `SIGNING_P12_PASSWORD`)
   under Settings > Secrets and variables > Actions. Back up the folder it creates. **Never make a second certificate.**
3. Repository Settings > Actions > General > Workflow permissions: allow read and write (or leave the default; the workflow asks for `contents: write`).

## Publishing an update
```bash
git tag v1.1.0
git push origin v1.1.0
```
That's all. GitHub builds the app, makes `ShakeDock-1.1.0.dmg` and a checksum, and publishes a release.
People who already have ShakeDock are offered the update within a day (or at once via menu bar icon > Check for Updates).
New people download the DMG from the repository's Releases page.

Use a higher number each time (1.1.0, then 1.1.1, 1.2.0 ...). Edit the release notes on GitHub if you want them nicer; they are shown in the update prompt.

## Making a DMG on your own Mac
```bash
./build.sh
scripts/make-dmg.sh      # creates build/ShakeDock-<version>.dmg
```
A DMG made this way has no update repository set, so that copy won't check for updates.

## What people see the first time
The app is signed with your own certificate, not an Apple Developer ID, so macOS shows "can't verify ShakeDock" on the first
launch of a downloaded copy. The DMG includes a "How to open" note: System Settings > Privacy & Security > Open Anyway.
Updates installed from inside the app don't show this again.
Joining the Apple Developer Program ($99/year) and notarising removes that first-launch warning; ask if you want that added.
