#!/bin/zsh
# Builds Eye Break, signs it, and installs it to ~/Applications.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="EyeBreak"
BUILD_DIR="$ROOT/build"
APP="$BUILD_DIR/$APP_NAME.app"
INSTALL_DIR="$HOME/Applications"
INSTALL_APP="$INSTALL_DIR/$APP_NAME.app"

echo "Stopping a running Eye Break, if any"
killall EyeBreak >/dev/null 2>&1 || true
sleep 0.4

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"

SDK="$(xcrun --show-sdk-path --sdk macosx)"
SIGN_IDENTITY="Developer ID Application: Sourabh Edake (3HZYXA495C)"
SOURCES=(
  "$ROOT/Sources/AppDelegate.swift"
  "$ROOT/Sources/BreakTiming.swift"
  "$ROOT/Sources/ScreenState.swift"
  "$ROOT/Sources/MeetingState.swift"
  "$ROOT/Sources/BreakStats.swift"
  "$ROOT/Sources/LaunchAtLoginManager.swift"
  "$ROOT/Sources/BreakCoordinator.swift"
  "$ROOT/Sources/BreakOverlayController.swift"
  "$ROOT/Sources/BreakScreenView.swift"
  "$ROOT/Sources/MenuBarController.swift"
  "$ROOT/Sources/UpdateManager.swift"
)

if ! security find-identity -v -p codesigning | grep -F "$SIGN_IDENTITY" >/dev/null; then
  echo "Missing signing identity: $SIGN_IDENTITY" >&2
  exit 1
fi

SLICE_DIR="$(mktemp -d)"
compile_slice() {
  local target="$1"
  local output="$2"
  swiftc \
    -parse-as-library \
    -O \
    -target "$target" \
    -sdk "$SDK" \
    -framework AppKit \
    -framework SwiftUI \
    -framework ServiceManagement \
    -framework CoreGraphics \
    -framework CoreAudio \
    -framework CoreMediaIO \
    -o "$output" \
    "${SOURCES[@]}"
}
compile_slice arm64-apple-macosx14.0 "$SLICE_DIR/EyeBreak-arm64"
compile_slice x86_64-apple-macosx14.0 "$SLICE_DIR/EyeBreak-x86_64"
lipo -create "$SLICE_DIR/EyeBreak-arm64" "$SLICE_DIR/EyeBreak-x86_64" -output "$APP/Contents/MacOS/$APP_NAME"
rm -rf "$SLICE_DIR"

ICON_DIR="$(mktemp -d)"
swiftc -target arm64-apple-macosx14.0 -sdk "$SDK" -framework AppKit -o "$ICON_DIR/make_icon" - <<'SWIFT'
import AppKit

let size = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let bounds = NSRect(x: 0, y: 0, width: size, height: size)
NSColor(srgbRed: 0.06, green: 0.05, blue: 0.10, alpha: 1).setFill()
bounds.fill()

let colors: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
    (0.22, 0.70, 280, 0.20, 0.45, 0.95),
    (0.72, 0.32, 420, 0.55, 0.30, 0.90),
    (0.58, 0.72, 260, 0.95, 0.48, 0.30)
]
for (cx, cy, diameter, r, g, b) in colors {
    let rect = NSRect(x: cx * 1024 - diameter / 2, y: cy * 1024 - diameter / 2, width: diameter, height: diameter)
    NSColor(srgbRed: r, green: g, blue: b, alpha: 0.9).setFill()
    NSBezierPath(ovalIn: rect).fill()
}

if let eye = NSImage(systemSymbolName: "eye", accessibilityDescription: nil) {
    let config = NSImage.SymbolConfiguration(pointSize: 460, weight: .light)
    let symbol = eye.withSymbolConfiguration(config) ?? eye
    let iconRect = NSRect(x: 262, y: 300, width: 500, height: 420)
    NSColor.white.set()
    symbol.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1)
}
image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    fputs("Could not draw the icon\n", stderr)
    exit(1)
}
let url = URL(fileURLWithPath: CommandLine.arguments[1])
try png.write(to: url)
SWIFT

ICON_PNG="$ICON_DIR/icon.png"
"$ICON_DIR/make_icon" "$ICON_PNG"
ICONSET="$ICON_DIR/AppIcon.iconset"
mkdir -p "$ICONSET"
for spec in "16:icon_16x16.png" "32:icon_16x16@2x.png" "32:icon_32x32.png" "64:icon_32x32@2x.png" "128:icon_128x128.png" "256:icon_128x128@2x.png" "256:icon_256x256.png" "512:icon_256x256@2x.png" "512:icon_512x512.png" "1024:icon_512x512@2x.png"; do
  pixels="${spec%%:*}"
  name="${spec##*:}"
  sips -z "$pixels" "$pixels" "$ICON_PNG" --out "$ICONSET/$name" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICON_DIR"

codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

mkdir -p "$INSTALL_DIR"
rm -rf "$INSTALL_APP"
ditto "$APP" "$INSTALL_APP"
codesign --verify --strict "$INSTALL_APP"

echo "Installed $INSTALL_APP"
echo "Signed with $SIGN_IDENTITY"
