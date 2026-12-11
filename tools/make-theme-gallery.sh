#!/usr/bin/env bash
# Renders assets/themes.png from the files in themes/, using the app's Theme code.
set -euo pipefail
cd "$(dirname "$0")/.."
TMP="$(mktemp -d)"
cp tools/make-theme-gallery.swift "$TMP/main.swift"
swiftc -O Sources/Notchodoro/{Profiles,Engine,Settings,SessionLog,Sound}.swift "$TMP/main.swift" -o "$TMP/gallery"
"$TMP/gallery" "$PWD"
rm -rf "$TMP"
