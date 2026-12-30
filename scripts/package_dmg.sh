#!/bin/sh
# Build a drag-to-Applications disk image: dist/Pluck-<version>.dmg
set -eu
cd "$(dirname "$0")/.."

APP="build/Pluck.app"
if [ ! -d "$APP" ]; then
    ./scripts/build_app.sh
fi

VERSION="${1:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)}"
DIST="dist"
STAGE="build/dmg-stage"
DMG="$DIST/Pluck-$VERSION.dmg"

rm -rf "$STAGE"
mkdir -p "$STAGE" "$DIST"
ditto "$APP" "$STAGE/Pluck.app"
cp "packaging/Read Me First.txt" "$STAGE/Read Me First.txt"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
diskutil image create from --volumeName "Pluck" --format UDZO "$STAGE" "$DMG" >/dev/null
rm -rf "$STAGE"
echo "Created $DMG"
