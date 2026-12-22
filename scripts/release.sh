#!/bin/bash
# Builds a release candidate: tests, Developer ID build, notarization, stapling,
# DMG, verification. The result stays in build/; nothing is published.
# Notarization uploads the app to Apple, so it needs --notarize.
#   SIGN_IDENTITY="Developer ID Application: NAME (TEAMID)" NOTARY_PROFILE=awake-online scripts/release.sh --notarize
#   scripts/release.sh --adhoc     no Apple account: ad hoc signed, no upload, <name>-unnotarized.dmg
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="$(sed -n 's/^VERSION=//p' scripts/build-app.sh)"
PRERELEASE="$(sed -n 's/^PRERELEASE=\([^ ]*\).*/\1/p' scripts/build-app.sh)"; VERSION="$VERSION${PRERELEASE:+-$PRERELEASE}"
APP=build/AwakeAndOnline.app; DMG="build/AwakeAndOnline-$VERSION.dmg"
fail() { echo "error: $*" >&2; exit 1; }
MODE="${1:-}"
case "$MODE" in
--adhoc) export SIGN_IDENTITY=-; DMG="build/AwakeAndOnline-$VERSION-unnotarized.dmg" ;;
--notarize)
    case "${SIGN_IDENTITY:-}" in "Developer ID Application:"*) ;; *) fail "set SIGN_IDENTITY to a Developer ID Application identity" ;; esac
    export SIGN_IDENTITY
    security find-identity -v -p codesigning | grep -qF "$SIGN_IDENTITY" || fail "identity not found in the keychain"
    [ -n "${NOTARY_PROFILE:-}" ] || fail "set NOTARY_PROFILE (xcrun notarytool store-credentials)"
    [ -z "$(git status --porcelain)" ] || fail "commit or stash your changes first"
    ;;
*) sed -n '2,7s/^# \{0,1\}//p' "$0"; exit 2 ;;
esac
grep -q "^## $VERSION " CHANGELOG.md || fail "CHANGELOG.md has no entry for $VERSION"
notarize() {   # prints Apple's log and stops unless the result is Accepted
    local result id
    result="$(xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json)" || true
    echo "$result"
    if [ "$(plutil -extract status raw - <<< "$result")" != Accepted ]; then
        id="$(plutil -extract id raw - <<< "$result")" && xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" || true
        fail "notarization of $1 was not accepted"
    fi
}
echo "== $VERSION: tests"; scripts/test.sh
echo "== build"; scripts/build-app.sh
if [ "$MODE" = --notarize ]; then
    echo "== notarize the app, so it opens offline after it leaves the DMG"
    ditto -c -k --keepParent "$APP" build/notarize.zip
    notarize build/notarize.zip
    xcrun stapler staple "$APP"
fi
echo "== package"; scripts/make-dmg.sh
if [ "$MODE" = --notarize ]; then
    echo "== notarize the DMG"
    notarize "$DMG"
    xcrun stapler staple "$DMG"
fi
echo "== verify"
STATUS=0; scripts/verify-release.sh "$DMG" || STATUS=1
{ echo "$VERSION $(git rev-parse HEAD)$([ -z "$(git status --porcelain)" ] || echo ' (uncommitted changes)')"; (cd build && shasum -a 256 "$(basename "$DMG")"); } | tee "$DMG.txt"
if [ "$MODE" = --adhoc ]; then echo "Not notarized: the FAIL rows above for Developer ID, timestamp, tickets and Gatekeeper are expected."; exit 0; fi
[ "$STATUS" = 0 ] || fail "verification failed"
echo "Release candidate ready: $DMG"
