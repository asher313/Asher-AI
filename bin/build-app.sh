#!/bin/zsh
# build-app.sh <repo> <destination.app> — compile the desktop app. Needs only
# Apple's Command Line Tools. Builds beside the destination and swaps it in, so
# a failed compile leaves the existing app alone.
set -eu
REPO="${1:A}"; APP="$2"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
NEW="$TMP/Asher AI.app"
mkdir -p "$NEW/Contents/MacOS" "$NEW/Contents/Resources"
xcrun swiftc -O -swift-version 5 -target arm64-apple-macos14.0 \
  "$REPO/desktop/main.swift" -o "$NEW/Contents/MacOS/Asher AI"
cp "$REPO/desktop/Info.plist" "$NEW/Contents/Info.plist"
cp "$REPO"/desktop/{screen.html,dock-base.png,dock-glow.png} "$NEW/Contents/Resources/"
cp "$REPO/assets/asher-ai-icon.icns" "$NEW/Contents/Resources/AppIcon.icns"
plutil -lint -s "$NEW/Contents/Info.plist"
codesign --force --sign - "$NEW"
codesign --verify --strict "$NEW"
rm -rf "$APP"
mv "$NEW" "$APP"
