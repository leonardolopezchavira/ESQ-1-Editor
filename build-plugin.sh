#!/bin/zsh
# Builds the Audio Unit extension and puts it inside "ESQ-1 Editor.app". Needs Xcode.
set -e
cd "$(dirname "$0")"
OUT=.build/plugin
rm -rf $OUT; mkdir -p $OUT
TARGET=arm64-apple-macos14.0
SDK=$(xcrun --sdk macosx --show-sdk-path)
SWIFTC="xcrun --sdk macosx swiftc -target $TARGET -sdk $SDK -O -application-extension -swift-version 5"
# ESQCore as a static library
$=SWIFTC -parse-as-library -module-name ESQCore -emit-module -emit-module-path $OUT/ESQCore.swiftmodule \
  -emit-library -static -o $OUT/libESQCore.a Sources/ESQCore/*.swift
# the app's model and views (all but its @main) plus the plug-in
APPSRC=(${(f)"$(ls Sources/ESQMulti/*.swift | grep -v '/App.swift$')"})
$=SWIFTC -parse-as-library -module-name ESQPlugin -I $OUT -L $OUT -lESQCore \
  $APPSRC Plugin/*.swift \
  -framework AudioToolbox -framework AVFoundation -framework CoreAudioKit -framework CoreMIDI -framework SwiftUI -framework AppKit \
  -Xlinker -e -Xlinker _NSExtensionMain -o $OUT/ESQPlugin
APPEX="ESQ-1 Editor.app/Contents/PlugIns/ESQ-1 Editor AU.appex"
rm -rf "$APPEX"; mkdir -p "$APPEX/Contents/MacOS"
cp $OUT/ESQPlugin "$APPEX/Contents/MacOS/ESQPlugin"
cp Plugin/Info.plist "$APPEX/Contents/Info.plist"
codesign --force --sign - --entitlements Plugin/ESQPlugin.entitlements "$APPEX"
echo "Built $APPEX"
