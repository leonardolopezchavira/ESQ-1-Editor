#!/bin/zsh
# Builds "ESQ-1 Editor.app" next to this script. The app needs only the Command Line Tools; the AU plug-ins need Xcode.
#   UNIVERSAL=1  build for Apple Silicon and Intel (needs Xcode)
#   VERSION=1.2  version shown in Finder (default 1.0)
set -e
cd "$(dirname "$0")"
VERSION=${VERSION:-1.0}
BUILD_NUMBER=${BUILD_NUMBER:-1}
swift run -c release ESQSelfTest
ARCHFLAGS=()
if [[ "$UNIVERSAL" == 1 ]]; then ARCHFLAGS=(--arch arm64 --arch x86_64); export PLUGIN_ARCHS="arm64 x86_64"; fi
swift build -c release $ARCHFLAGS --product ESQMulti
BIN="$(swift build -c release $ARCHFLAGS --show-bin-path)/ESQMulti"
APP="ESQ-1 Editor.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ESQMulti"
cp -R Resources/Fonts Resources/metal.jpg Resources/AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>ESQ-1 Editor</string>
  <key>CFBundleDisplayName</key><string>ESQ-1 Editor</string>
  <key>CFBundleIdentifier</key><string>local.esqmulti</string>
  <key>CFBundleExecutable</key><string>ESQMulti</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
</dict></plist>
PLIST
# Audio Unit plug-ins (need Xcode; skipped with only the Command Line Tools)
if xcodebuild -version >/dev/null 2>&1; then ./build-plugin.sh; else echo "Xcode not found: skipping the AU plug-ins"; fi
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
# re-register the rebuilt plug-ins so hosts see them straight away
pluginkit -a "$APP/Contents/PlugIns/ESQ-1 Editor AU.appex" 2>/dev/null || true
echo "Built $(pwd)/$APP"
