#!/bin/sh
# Builds build/AwakeAndOnline.app (release, ad hoc signed). No paid Apple
# Developer account is required. Works with the Command Line Tools alone.
set -eu
cd "$(dirname "$0")/.."

PRODUCT=AwakeAndOnline
APP_NAME=AwakeAndOnline
DISPLAY_NAME="Awake & Online"
BUNDLE_ID=online.awakeand.app
# --test: ~/Applications/AwakeAndOnlineTest.app with its own settings, history and permissions.
# It can run next to the installed app and shares nothing with it. For development only.
if [ "${1:-}" = "--test" ]; then
    APP_NAME=AwakeAndOnlineTest
    DISPLAY_NAME="Awake & Online Test"
    BUNDLE_ID=online.awakeand.app.test
fi
VERSION=1.2.0
PRERELEASE=   # for example beta.1: part of the tag and the file name
# Optional: a code-signing identity from your keychain (e.g. a self-signed
# "Awake & Online Dev" certificate). A stable identity keeps the same
# designated requirement across rebuilds, so the Accessibility grant survives.
# Default "-" = ad hoc: the grant must be renewed after every rebuild.
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
APP="build/$APP_NAME.app"
# Spotlight skips folders that end in .noindex; "build" is only a link to one.
if [ ! -L build ]; then
    if [ -d build ]; then mv build build.noindex; else mkdir -p build.noindex; fi
    ln -s build.noindex build
fi

# The Command Line Tools 27 lack the SwiftUI macro plugin that their macOS 27 SDK needs.
# The macOS 26 SDK in the same package builds without it.
CLT=/Library/Developer/CommandLineTools
if [ -z "${SDKROOT:-}" ] && [ "$(xcode-select -p)" = "$CLT" ] && [ -d "$CLT/SDKs/MacOSX26.sdk" ]; then
    export SDKROOT="$CLT/SDKs/MacOSX26.sdk"
fi

# No debug info: Swift 6.2 crashes while writing it for SessionTimelineChart.
swift build -c release --product "$PRODUCT" -Xswiftc -gnone
BIN="$(swift build -c release --show-bin-path)/$PRODUCT"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"
# App icon, generated from the brand geometry (scripts/design-snapshots.sh --assets).
cp Assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>$APP_NAME</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>LSHasLocalizedDisplayName</key><true/>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>LSUIElement</key><true/>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSHumanReadableCopyright</key><string>© 2026 Kamil Ousta. MIT License.</string>
</dict>
</plist>
PLIST
# Finder shows "Awake & Online" and the file keeps its name. macOS does this only while
# CFBundleDisplayName above equals the file name, so a renamed app shows its new name.
mkdir "$APP/Contents/Resources/en.lproj"
printf 'CFBundleDisplayName = "%s";\nCFBundleName = "%s";\n' "$DISPLAY_NAME" "$DISPLAY_NAME" > "$APP/Contents/Resources/en.lproj/InfoPlist.strings"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Notarization needs a secure timestamp; ad hoc and self-signed builds don't get one.
case "$SIGN_IDENTITY" in "Developer ID"*) TIMESTAMP=--timestamp ;; *) TIMESTAMP=--timestamp=none ;; esac
codesign --force --sign "$SIGN_IDENTITY" --identifier "$BUNDLE_ID" --options runtime "$TIMESTAMP" "$APP"
codesign --verify --strict --verbose=1 "$APP"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
if [ "${1:-}" = "--test" ]; then
    # The one copy that Spotlight finds. Earlier test builds go to the Trash; their settings and history stay.
    mkdir -p "$HOME/Applications"
    for old in "$HOME"/Applications/AwakeAndOnlineTest*.app; do [ ! -d "$old" ] || trash "$old"; done
    mv "$APP" "$HOME/Applications/"
    echo "Built $HOME/Applications/$APP_NAME.app (signed: $SIGN_IDENTITY)"
    exit 0
fi
echo "Built $(pwd)/$APP (signed: $SIGN_IDENTITY)"
