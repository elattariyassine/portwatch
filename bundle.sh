#!/bin/sh
# Builds a release binary and wraps it in build/Portwatch.app (ad-hoc signed).
set -e
VERSION="${VERSION:-0.2.0}"  # the release workflow sets these from the tag and run number
BUILD="${BUILD:-2}"
cd "$(dirname "$0")"
swift build -c release
APP=build/Portwatch.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp brand/Portwatch.icns "$APP/Contents/Resources/Portwatch.icns"
cp .build/release/Portwatch "$APP/Contents/MacOS/Portwatch"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Portwatch</string>
  <key>CFBundleIdentifier</key><string>dev.portwatch.Portwatch</string>
  <key>CFBundleIconFile</key><string>Portwatch</string>
  <key>CFBundleExecutable</key><string>Portwatch</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
echo "Built $APP"

# Release asset
ditto -c -k --keepParent "$APP" build/Portwatch.zip  # attach to a GitHub Release; the site links to releases/latest
