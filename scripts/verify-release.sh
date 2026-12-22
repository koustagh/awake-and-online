#!/bin/bash
# Checks a built .app or .dmg against the requirements for a notarized release.
# Read-only. Prints PASS, FAIL or NOT VERIFIED per item; exits 1 if anything fails.
#   scripts/verify-release.sh [path]     default: build/AwakeAndOnline.app
set -uo pipefail
cd "$(dirname "$0")/.."
TARGET="${1:-build/AwakeAndOnline.app}"; FAILED=0; MOUNT=""
[ -e "$TARGET" ] || { echo "Not found: $TARGET" >&2; exit 2; }
row() { printf '%-13s %-28s %s\n' "$1" "$2" "$3"; if [ "$1" = FAIL ]; then FAILED=1; fi; }
check() { if [ "$1" = 0 ]; then row PASS "$2" "$3"; else row FAIL "$2" "${4:-$3}"; fi; }
is() { [ "$1" = "$2" ]; echo $?; }
trap '[ -z "$MOUNT" ] || hdiutil detach -quiet "$MOUNT"' EXIT

APP="$TARGET"
case "$TARGET" in *.dmg)
    codesign --verify --strict "$TARGET" 2>/dev/null; check $? "DMG signature" "valid" "image is not signed"
    xcrun stapler validate -q "$TARGET" >/dev/null 2>&1; check $? "DMG notarization ticket" "stapled" "no ticket stapled"
    MOUNT="$(mktemp -d)"
    hdiutil attach -quiet -readonly -nobrowse -mountpoint "$MOUNT" "$TARGET" || { MOUNT=""; row FAIL "DMG mounts" "hdiutil attach failed"; exit 1; }
    APP="$MOUNT/AwakeAndOnline.app"
    check "$(is "$(readlink "$MOUNT/Applications")" /Applications)" "Applications shortcut" "present" "missing"
    cmp -s "$MOUNT/.background/background.tiff" Assets/DMG/background.tiff && cmp -s "$MOUNT/.DS_Store" Assets/DMG/DS_Store
    check $? "Installer window" "branded layout" "differs from Assets/DMG"
    ! touch "$MOUNT/.write-test" 2>/dev/null; check $? "Read-only image" "yes" "writable" ;;
esac
SIGNATURE="$(codesign -dvv "$APP" 2>&1)"; BINARY="$APP/Contents/MacOS/AwakeAndOnline"
plist() { plutil -extract "$1" raw "$APP/Contents/Info.plist"; }
has() { grep -q "$1" <<< "$SIGNATURE"; echo $?; }
codesign --verify --strict "$APP" 2>/dev/null; check $? "App signature" "valid and complete" "invalid"
check "$(has '^Authority=Developer ID Application')" "Developer ID" "$(grep -m1 ^TeamIdentifier <<< "$SIGNATURE")" "$(grep -m1 -E '^(Signature|Authority)' <<< "$SIGNATURE")"
check "$(has '^Timestamp=')" "Secure timestamp" "present" "missing"
check "$(has 'flags=.*runtime')" "Hardened runtime" "on" "off"
xcrun stapler validate -q "$APP" >/dev/null 2>&1; check $? "App notarization ticket" "stapled" "no ticket stapled"
# Outputs are captured first: with pipefail, a failing or interrupted command in
# front of grep would otherwise turn a match into a wrong PASS.
ENTITLEMENTS="$(codesign -d --entitlements - "$APP" 2>/dev/null)"
check "$(grep -q 'get-task-allow' <<< "$ENTITLEMENTS" && echo 1 || echo 0)" "No debug entitlement" "none" "get-task-allow is set"
check "$(is "$(plist CFBundleIdentifier)" online.awakeand.app)" "Bundle ID" "$(plist CFBundleIdentifier)"
SCRIPT_VERSION="$(sed -n 's/^VERSION=//p' scripts/build-app.sh)"
check "$(is "$(plist CFBundleShortVersionString)" "$SCRIPT_VERSION")" "Version" "$SCRIPT_VERSION" "app $(plist CFBundleShortVersionString), build script $SCRIPT_VERSION"
grep -qE "^## $SCRIPT_VERSION(-[a-z0-9.]+)? " CHANGELOG.md; check $? "Changelog entry" "$SCRIPT_VERSION" "no entry for $SCRIPT_VERSION"
MINIMUM="$(vtool -show-build "$BINARY" | awk '/minos/ { print $2; exit }')"
check "$(is "$MINIMUM" "$(plist LSMinimumSystemVersion)")" "Minimum macOS" "$MINIMUM" "binary $MINIMUM, Info.plist $(plist LSMinimumSystemVersion)"
row PASS "Architecture" "$(lipo -archs "$BINARY")"
LIBRARIES="$(otool -L "$BINARY" | tail -n +2)"
check "$([ -n "$LIBRARIES" ] && ! grep -qvE '^[[:space:]]+(/System/|/usr/lib/)' <<< "$LIBRARIES"; echo $?)" "System libraries only" "yes" "links other libraries"
GATEKEEPER="$(spctl --status 2>&1)"
if [[ "$GATEKEEPER" == *disabled* ]]; then
    row "NOT VERIFIED" "Gatekeeper" "turned off on this Mac; test a downloaded copy on another Mac"
else
    spctl -a -t exec "$APP" 2>/dev/null; check $? "Gatekeeper" "accepted" "rejected"
fi
exit $FAILED
