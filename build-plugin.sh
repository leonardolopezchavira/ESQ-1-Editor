#!/bin/zsh
# Builds the Audio Unit extension and puts it inside "ESQ-1 Editor.app". Needs Xcode.
set -e
cd "$(dirname "$0")"
OUT=.build/plugin
rm -rf $OUT; mkdir -p $OUT
SDK=$(xcrun --sdk macosx --show-sdk-path)
# PLUGIN_ARCHS="arm64 x86_64" builds a universal plug-in; the default is this Mac's architecture
ARCHS=(${=PLUGIN_ARCHS:-$(uname -m)})
APPSRC=(${(f)"$(ls Sources/ESQMulti/*.swift | grep -v '/App.swift$')"})
SLICES=()
for ARCH in $ARCHS; do
  A=$OUT/$ARCH; mkdir -p $A
  SWIFTC="xcrun --sdk macosx swiftc -target $ARCH-apple-macos14.0 -sdk $SDK -O -application-extension -swift-version 5"
  # ESQCore as a static library
  $=SWIFTC -parse-as-library -module-name ESQCore -emit-module -emit-module-path $A/ESQCore.swiftmodule \
    -emit-library -static -o $A/libESQCore.a Sources/ESQCore/*.swift
  # the app's model and views (all but its @main) plus the plug-in
  $=SWIFTC -parse-as-library -module-name ESQPlugin -I $A -L $A -lESQCore \
    $APPSRC Plugin/*.swift \
    -framework AudioToolbox -framework AVFoundation -framework CoreAudioKit -framework CoreMIDI -framework SwiftUI -framework AppKit \
    -Xlinker -e -Xlinker _NSExtensionMain -o $A/ESQPlugin
  SLICES+=($A/ESQPlugin)
done
lipo -create $SLICES -output $OUT/ESQPlugin
APPEX="ESQ-1 Editor.app/Contents/PlugIns/ESQ-1 Editor AU.appex"
rm -rf "$APPEX"; mkdir -p "$APPEX/Contents/MacOS" "$APPEX/Contents/Resources"
cp $OUT/ESQPlugin "$APPEX/Contents/MacOS/ESQPlugin"
cp Plugin/Info.plist "$APPEX/Contents/Info.plist"
cp -R Resources/Fonts Resources/metal.jpg "$APPEX/Contents/Resources/"
codesign --force --sign - --entitlements Plugin/ESQPlugin.entitlements "$APPEX"
echo "Built $APPEX"
