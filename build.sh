#!/bin/sh
# Builds "Scene Reader.app" next to this script.
set -e
cd "$(dirname "$0")"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/SceneReader"

APP="Scene Reader.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/SceneReader"
cp Info.plist "$APP/Contents/Info.plist"
# Settings installs voices with these.
mkdir -p "$APP/Contents/Resources/voices"
cp setup-voices.sh "$APP/Contents/Resources/"
cp voices/*.py "$APP/Contents/Resources/voices/"
cp -R voices/moods "$APP/Contents/Resources/voices/"
# Sound effects for the stage directions.
cp -R effects "$APP/Contents/Resources/"
# Actors to compare with in Voice Check.
cp -R examples "$APP/Contents/Resources/"
# Record which version this is, for the updater.
COMMIT="${SR_COMMIT:-$(git rev-parse HEAD 2>/dev/null || true)}"
plutil -insert SRCommit -string "$COMMIT" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"

echo
echo "Built: $(pwd)/$APP"
echo "Open it with:  open \"$APP\""
