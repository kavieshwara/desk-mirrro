#!/bin/sh
set -eu
cd "$(dirname "$0")"

APP="Desk Mirrro.app"
BUILD_ROOT="$(mktemp -d /private/tmp/mirrordesk-build.XXXXXX)"
STAGED_APP="$BUILD_ROOT/$APP"
CONTENTS="$STAGED_APP/Contents"
SUCCESS=0

cleanup() {
  rm -rf "$BUILD_ROOT"
}
trap cleanup EXIT

mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources" "$BUILD_ROOT/module-cache"
swiftc -O -parse-as-library -framework AppKit -framework Network -framework WebKit \
  -module-cache-path "$BUILD_ROOT/module-cache" \
  DeskMirrro.swift -o "$CONTENTS/MacOS/DeskMirrro"
cp index.html styles.css app.js "$CONTENTS/Resources/"
cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>DeskMirrro</string>
  <key>CFBundleIdentifier</key><string>io.github.kavieshwara.deskmirrro</string>
  <key>CFBundleName</key><string>Desk Mirrro</string>
  <key>CFBundleDisplayName</key><string>Desk Mirrro</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSScreenCaptureUsageDescription</key><string>Desk Mirrro lets you choose a screen or window to share with a receiver window.</string>
  <key>NSLocalNetworkUsageDescription</key><string>Desk Mirrro shares its receiver page with another computer and relays local connection setup between the two computers.</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

xattr -cr "$STAGED_APP"
codesign --force --sign - "$STAGED_APP"
codesign --verify --strict --deep "$STAGED_APP"

rm -rf "$APP"
mv "$STAGED_APP" "$APP"
SUCCESS=1
echo "Built and verified $APP"
