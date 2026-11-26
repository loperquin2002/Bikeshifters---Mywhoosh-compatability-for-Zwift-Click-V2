#!/usr/bin/env bash
# Builds BikeShifters.app into ./build. Works with just the Xcode Command Line Tools.
#
#   scripts/build-app.sh                # release build → build/BikeShifters.app
#   scripts/build-app.sh --install      # …and install to /Applications, then launch it
#   scripts/build-app.sh debug          # debug build
#
# Signing: uses the "BikeShifters Local Signing" certificate if it exists
# (create it once with scripts/create-signing-cert.sh), otherwise an ad-hoc signature.
# A stable certificate gives the app the same identity in every build, which is what macOS
# permissions are tied to; override with SIGN_IDENTITY="…".
set -euo pipefail

CONFIG=release
INSTALL=0
for arg in "$@"; do
    case "$arg" in
        --install) INSTALL=1 ;;
        debug|release) CONFIG="$arg" ;;
        *) echo "Unknown argument: $arg" >&2; exit 1 ;;
    esac
done

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/BikeShifters.app"
LOCAL_CERT="BikeShifters Local Signing"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    IDENTITY="$SIGN_IDENTITY"
elif security find-certificate -c "$LOCAL_CERT" >/dev/null 2>&1; then
    IDENTITY="$LOCAL_CERT"
else
    IDENTITY="-"
    echo "note: no signing certificate found – using ad-hoc signing (run scripts/create-signing-cert.sh)"
fi

cd "$ROOT"
swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/BikeShifters"

# App icon (regenerated only when the drawing script changes).
ICNS="$ROOT/build/AppIcon.icns"
if [[ ! -f "$ICNS" || "$ROOT/scripts/make-icon.swift" -nt "$ICNS" ]]; then
    swift "$ROOT/scripts/make-icon.swift" "$ROOT/build/AppIcon.iconset"
    iconutil -c icns "$ROOT/build/AppIcon.iconset" -o "$ICNS"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/BikeShifters"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ICNS" "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign "$IDENTITY" --options runtime \
    --entitlements "$ROOT/Resources/BikeShifters.entitlements" "$APP"
echo "Built $APP (signed with: $IDENTITY)"

if [[ "$INSTALL" == 1 ]]; then
    DEST="/Applications/BikeShifters.app"
    if [[ -e "$DEST" ]]; then
        # Only ever replace our own app.
        EXISTING="$(plutil -extract CFBundleIdentifier raw "$DEST/Contents/Info.plist" 2>/dev/null || true)"
        if [[ "$EXISTING" != "local.bikeshifters.BikeShifters" ]]; then
            echo "error: $DEST is a different app (${EXISTING:-unknown}); not replacing it" >&2
            exit 1
        fi
    fi
    osascript -e 'quit app id "local.bikeshifters.BikeShifters"' >/dev/null 2>&1 || true
    pkill -x BikeShifters 2>/dev/null || true
    rm -rf "$DEST"
    ditto "$APP" "$DEST"
    # Make Finder / Launchpad / Spotlight pick up the new icon right away.
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST"
    touch "$DEST"
    echo "Installed $DEST"
    open "$DEST"
fi
