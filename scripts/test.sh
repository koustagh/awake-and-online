#!/bin/sh
# Runs the unit tests. With only the Command Line Tools installed, the
# swift-testing macro plugin lives in a subfolder that must be passed explicitly.
set -e
cd "$(dirname "$0")/.."
# Without Xcode, the macOS 26 SDK: see build-app.sh.
CLT=/Library/Developer/CommandLineTools
if [ -z "${SDKROOT:-}" ] && [ "$(xcode-select -p)" = "$CLT" ] && [ -d "$CLT/SDKs/MacOSX26.sdk" ]; then
    export SDKROOT="$CLT/SDKs/MacOSX26.sdk"
fi
# Swift 6.2 crashes while writing debug info for SessionTimelineChart: see build-app.sh.
case "$(swift --version 2>/dev/null)" in *"Swift version 6.2"*) set -- -Xswiftc -gnone "$@" ;; esac
PLUGIN=/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
if [ -d "$PLUGIN" ] && ! xcodebuild -version >/dev/null 2>&1; then
    exec swift test -Xswiftc -plugin-path -Xswiftc "$PLUGIN" "$@"
fi
exec swift test "$@"
