#!/bin/zsh
# Builds a Developer ID signed disk image the team can open and drag into Applications.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
SIGN_IDENTITY="Developer ID Application: Sourabh Edake (3HZYXA495C)"
APP="$ROOT/build/EyeBreak.app"
DIST="$ROOT/dist"

"$ROOT/build.sh"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG="$DIST/EyeBreak-$VERSION.dmg"
STAGE="$(mktemp -d)"

mkdir -p "$DIST"
rm -f "$DMG"
ditto "$APP" "$STAGE/Eye Break.app"
ln -s /Applications "$STAGE/Applications"

hdiutil create \
  -volname "Eye Break" \
  -srcfolder "$STAGE" \
  -ov \
  -format UDZO \
  "$DMG"
rm -rf "$STAGE"

codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
codesign --verify --verbose=2 "$DMG"

echo "Installer: $DMG"
