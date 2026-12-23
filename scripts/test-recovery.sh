#!/bin/bash
# Kills the release app during a session and checks what the next launch recovers.
# Uses an isolated copy with its own bundle ID and home folder: the installed app,
# its settings and its history are not touched. No network, about 15 seconds.
#   scripts/test-recovery.sh [app]     default: build/AwakeAndOnline.app
# LAUNCH_WAIT=15 gives a slow machine more seconds for each start.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="${1:-build/AwakeAndOnline.app}"; WORK="$(mktemp -d)"; ID=online.awakeand.recovery-test; PID=""
trap '[ -z "$PID" ] || kill -9 "$PID" 2>/dev/null || true; defaults delete $ID 2>/dev/null || true' EXIT
cp -R "$APP" "$WORK/T.app"
plutil -replace CFBundleIdentifier -string "$ID" "$WORK/T.app/Contents/Info.plist"
codesign --force --sign - "$WORK/T.app" 2>/dev/null
mkdir "$WORK/home"
JSON='{"keepAwakeEnabled":true,"networkMonitorEnabled":true,"schedule":{"enabled":true,"weekdays":[1,2,3,4,5,6,7],"startMinute":0,"stopMinute":1439}}'
launch() {   # an all-day schedule starts the session without any UI
    CFFIXED_USER_HOME="$WORK/home" "$WORK/T.app/Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$WORK/T.app/Contents/Info.plist")" \
        -settings.v1 "<$(printf %s "$JSON" | xxd -p | tr -d '\n')>" -welcome.shown YES "$@" >/dev/null 2>&1 &
    PID=$!; disown
    sleep "${LAUNCH_WAIT:-4}"
}
held() { pmset -g assertions | grep -c "pid $PID(" || true; }
DATA="$WORK/home/Library/Application Support/$ID"
launch -schedule.handledWindowStart none
[ -f "$DATA/session.json" ] || { echo "FAIL: no checkpoint while running"; exit 1; }
[ "$(held)" -gt 0 ] || { echo "FAIL: no assertion while running"; exit 1; }
kill -9 "$PID"; sleep 1
[ "$(held)" -eq 0 ] || { echo "FAIL: assertion left after the kill"; exit 1; }
JSON='{"keepAwakeEnabled":true}'
launch
[ "$(held)" -eq 0 ] || { echo "FAIL: the recovered session was resumed"; exit 1; }
[ ! -f "$DATA/session.json" ] || { echo "FAIL: checkpoint not removed"; exit 1; }
python3 -I - "$DATA/history.json" <<'P'
import json, sys
h = json.load(open(sys.argv[1]))
assert len(h) == 1 and h[0]["isIncomplete"] is True and h[0]["endReason"] == "quit", h
print("PASS: one incomplete session recovered, nothing resumed, no assertion left")
P
