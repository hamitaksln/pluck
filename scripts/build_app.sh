#!/bin/sh
# Build Pluck.app (binary + Info.plist + ad-hoc signature).
set -eu
cd "$(dirname "$0")/.."

if [ -n "${BLOOD:-}" ]; then
    :
elif [ -x "$HOME/.blood/bin/blood" ]; then
    BLOOD="$HOME/.blood/bin/blood"
else
    BLOOD=blood
fi

# On hosts with old Command Line Tools, prefer the local Clang 16 + SDK wrapper.
if [ -z "${BLOOD_CC:-}" ] && [ -x "$HOME/.local/bin/blood-cc/clang" ]; then
    export BLOOD_CC="$HOME/.local/bin/blood-cc/clang"
fi

APP="build/Pluck.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
if [ -f assets/AppIcon.icns ]; then
    cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
"$BLOOD" build pluck.main -o "$APP/Contents/MacOS/Pluck"

if command -v codesign >/dev/null 2>&1; then
    # Ad-hoc signing normally derives the designated requirement from the binary's CDHash,
    # which changes on every rebuild and silently invalidates the Screen Recording TCC grant.
    # Pinning the requirement to the bundle identifier keeps the grant valid across rebuilds.
    codesign --force --deep --sign - \
        --requirements '=designated => identifier "com.pluck.app"' "$APP" >/dev/null 2>&1 || true
fi

echo "Built $APP"
