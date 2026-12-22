#!/bin/sh
# Runs the unit tests. With only the Command Line Tools installed, the
# swift-testing macro plugin lives in a subfolder that must be passed explicitly.
set -e
cd "$(dirname "$0")/.."
PLUGIN=/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
if [ -d "$PLUGIN" ] && ! xcodebuild -version >/dev/null 2>&1; then
    exec swift test -Xswiftc -plugin-path -Xswiftc "$PLUGIN" "$@"
fi
exec swift test "$@"
