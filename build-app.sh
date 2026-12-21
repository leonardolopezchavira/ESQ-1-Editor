#!/bin/zsh
# Builds "ESQ Multi.app" next to this script. The app needs only the Command Line Tools; the AU plug-ins need Xcode.
set -e
cd "$(dirname "$0")"
swift run -c release ESQSelfTest
swift build -c release --product ESQMulti
BIN="$(swift build -c release --show-bin-path)/ESQMulti"
APP="ESQ Multi.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ESQMulti"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>ESQ Multi</string>
  <key>CFBundleDisplayName</key><string>ESQ Multi</string>
  <key>CFBundleIdentifier</key><string>local.esqmulti</string>
  <key>CFBundleExecutable</key><string>ESQMulti</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
</dict></plist>
PLIST
# Audio Unit plug-ins (need Xcode; skipped with only the Command Line Tools)
if xcodebuild -version >/dev/null 2>&1; then ./build-plugin.sh; else echo "Xcode not found: skipping the AU plug-ins"; fi
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $(pwd)/$APP"
