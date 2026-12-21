#!/bin/zsh
# Packages "ESQ-1 Editor.app" (built by build-app.sh) into a drag-to-Applications disk image.
#   ./make-dmg.sh [version]    ->  ESQ-1-Editor-<version>.dmg
set -e
cd "$(dirname "$0")"
VERSION=${1:-${VERSION:-1.0}}
APP="ESQ-1 Editor.app"
[[ -d "$APP" ]] || { echo "Build the app first: ./build-app.sh"; exit 1; }
STAGE=.build/dmg
rm -rf $STAGE; mkdir -p $STAGE
cp -R "$APP" $STAGE/
ln -s /Applications $STAGE/Applications
cat > "$STAGE/Read Me First.txt" <<TXT
ESQ-1 Editor $VERSION

1. Drag "ESQ-1 Editor" onto the Applications folder.
2. Open it once from Applications. That also registers the Audio Unit plug-ins
   (ESQ-1 Editor: Basic, Multi and Sat) for Logic, MainStage and other hosts.

This build is not signed by an Apple developer account, so the first time
macOS says it can't check the app. Open System Settings > Privacy & Security,
scroll down and click "Open Anyway" next to ESQ-1 Editor, then confirm.

On the ESQ-1, set the MIDI page to ENABLE = KEYS+CT+PC+SS+SX, then pick the
MIDI ports on the app's Setup page.
TXT
DMG="ESQ-1-Editor-$VERSION.dmg"
rm -f "$DMG"
hdiutil create -quiet -volname "ESQ-1 Editor $VERSION" -srcfolder $STAGE -fs HFS+ -format UDZO -ov "$DMG"
echo "Built $(pwd)/$DMG"
