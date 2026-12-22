#!/bin/sh
# Packages build/AwakeAndOnline.app into a read-only disk image with the branded
# window (Assets/DMG, made by scripts/dmg-layout.sh) and an Applications shortcut,
# then mounts it and verifies the copy inside. Needs only macOS tools and opens
# no windows. scripts/release.sh runs the whole release, including notarization.
#   with a Developer ID in SIGN_IDENTITY   build/AwakeAndOnline-<version>.dmg, signed
#   otherwise                              build/AwakeAndOnline-<version>-unnotarized.dmg: macOS blocks it until
#                                          the user allows it (docs/DISTRIBUTION.md)
set -eu
cd "$(dirname "$0")/.."
APP=build/AwakeAndOnline.app
VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")"
PRERELEASE="$(sed -n 's/^PRERELEASE=\([^ ]*\).*/\1/p' scripts/build-app.sh)"; VERSION="$VERSION${PRERELEASE:+-$PRERELEASE}"
VOLUME="Awake & Online"   # Assets/DMG/DS_Store finds the background through this name
case "${SIGN_IDENTITY:-}" in
"Developer ID"*) DMG="build/AwakeAndOnline-$VERSION.dmg" ;;
*) DMG="build/AwakeAndOnline-$VERSION-unnotarized.dmg" ;;
esac
codesign --verify --strict "$APP"
WORK="$(mktemp -d)"   # left for the system to clean up
mkdir -p "$WORK/image/.background" "$WORK/mount"
ditto "$APP" "$WORK/image/AwakeAndOnline.app"
ln -s /Applications "$WORK/image/Applications"
cp Assets/DMG/background.tiff "$WORK/image/.background/background.tiff"
cp Assets/DMG/DS_Store "$WORK/image/.DS_Store"
cp Assets/AppIcon.icns "$WORK/image/.VolumeIcon.icns"
hdiutil create -quiet -format UDRW -fs HFS+ -volname "$VOLUME" -srcfolder "$WORK/image" "$WORK/writable.dmg"
# The custom icon flag belongs to the volume itself, so it is set on a mounted copy.
hdiutil attach -quiet -nobrowse -mountpoint "$WORK/mount" "$WORK/writable.dmg"
xattr -wx com.apple.FinderInfo "0000000000000000040000000000000000000000000000000000000000000000" "$WORK/mount" || { hdiutil detach -quiet "$WORK/mount"; exit 1; }
hdiutil detach -quiet "$WORK/mount"
hdiutil convert -quiet -ov -format UDZO -imagekey zlib-level=9 "$WORK/writable.dmg" -o "$DMG"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$WORK/mount" "$DMG"
STATUS=0
codesign --verify --strict "$WORK/mount/AwakeAndOnline.app" || STATUS=1
hdiutil detach -quiet "$WORK/mount"
[ "$STATUS" = 0 ] || { echo "The app inside $DMG failed verification" >&2; exit 1; }
case "${SIGN_IDENTITY:-}" in
"Developer ID"*) codesign --sign "$SIGN_IDENTITY" --timestamp "$DMG" ;;
*) echo "Warning: no Developer ID, so this image is not notarized and macOS blocks it by default. Say so wherever you share it." >&2 ;;
esac
echo "Packaged $DMG"
shasum -a 256 "$DMG"
