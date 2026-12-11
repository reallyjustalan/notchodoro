#!/usr/bin/env bash
# Builds build/Notchodoro.app (universal: Apple Silicon + Intel).
#
#   ./build.sh            build the app
#   ./build.sh --install  build, copy to /Applications and launch
#   ./build.sh --release  build + zip for distribution (build/Notchodoro-<version>.zip) and print its sha256
#
# Signing: ad-hoc by default. To ship a signed + notarized build (needs the $99 Apple Developer Program):
#   export DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)"
#   export NOTARY_PROFILE="notary"   # created once with: xcrun notarytool store-credentials notary ...
#   ./build.sh --release
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Notchodoro.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
SCRATCH="$HOME/Library/Caches/notchodoro-build" # outside iCloud-synced Desktop
ARCHS=(--arch arm64 --arch x86_64)

swift build -c release --scratch-path "$SCRATCH" "${ARCHS[@]}"
BIN="$(swift build -c release --scratch-path "$SCRATCH" "${ARCHS[@]}" --show-bin-path)/Notchodoro"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Notchodoro"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns" # regenerate with tools/make-icon.sh
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$APP/Contents/Info.plist" 2>/dev/null)" == "AppIcon" ]] \
    || { echo "error: CFBundleIconFile missing from Info.plist" >&2; exit 1; }

if [[ -n "${DEVELOPER_ID:-}" ]]; then
    codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" "$APP"
else
    codesign --force --sign - "$APP" >/dev/null
fi
echo "Built $APP v$VERSION ($(du -sh "$APP" | cut -f1), $(lipo -archs "$APP/Contents/MacOS/Notchodoro"))"

case "${1:-}" in
--install)
    DEST="/Applications"
    [[ -w "$DEST" ]] || DEST="$HOME/Applications"
    mkdir -p "$DEST"
    pkill -x Notchodoro 2>/dev/null || true
    sleep 0.5
    rm -rf "$DEST/Notchodoro.app"
    cp -R "$APP" "$DEST/"
    open "$DEST/Notchodoro.app"
    echo "Installed to $DEST/Notchodoro.app"
    ;;
--release)
    ZIP="build/Notchodoro-$VERSION.zip"
    rm -f "$ZIP"
    if [[ -n "${DEVELOPER_ID:-}" && -n "${NOTARY_PROFILE:-}" ]]; then
        ditto -c -k --keepParent "$APP" "$ZIP"
        xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$APP"
        rm -f "$ZIP"
    fi
    ditto -c -k --keepParent "$APP" "$ZIP" # ditto keeps the code signature intact
    echo "Release: $ZIP"
    echo "sha256:  $(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
    ;;
esac
