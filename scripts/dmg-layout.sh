#!/bin/sh
# Regenerates Assets/DMG: the installer window's background and its Finder layout.
# Needed only after a design change; releases use the committed files. The layout is
# a .DS_Store, written by two pinned Python packages in a temporary environment.
set -eu
cd "$(dirname "$0")/.."
VOLUME="/Volumes/Awake & Online"   # the background is stored as an alias to this path
[ ! -e "$VOLUME" ] || { echo "error: eject $VOLUME first" >&2; exit 1; }
WORK="$(mktemp -d)"   # left for the system to clean up
swift run --quiet DesignSnapshots dmg "$WORK/art"
mkdir -p Assets/DMG "$WORK/image/.background"
tiffutil -cathidpicheck "$WORK/art/background.png" "$WORK/art/background@2x.png" -out Assets/DMG/background.tiff 2>/dev/null
cp Assets/DMG/background.tiff "$WORK/image/.background/"
python3 -m venv "$WORK/venv"
"$WORK/venv/bin/pip" install --quiet --disable-pip-version-check ds-store==1.3.1 mac-alias==2.2.2
hdiutil create -quiet -format UDRW -fs HFS+ -volname "Awake & Online" -srcfolder "$WORK/image" "$WORK/layout.dmg"
hdiutil attach -quiet -nobrowse "$WORK/layout.dmg"
STATUS=0
"$WORK/venv/bin/python" scripts/dmg-layout.py "$VOLUME" "$WORK/DS_Store" || STATUS=1
hdiutil detach -quiet "$VOLUME"
[ "$STATUS" = 0 ] || exit 1
cp "$WORK/DS_Store" Assets/DMG/DS_Store
echo "Wrote Assets/DMG"
