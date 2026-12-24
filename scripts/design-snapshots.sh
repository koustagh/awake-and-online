#!/bin/sh
# Design review screenshots (light and dark) from fake data: no network, no
# power assertion, no pointer movement, isolated defaults.
# The tool runs from a temporary .app started with `open`, because only a
# launched app becomes active. It shows real windows for about a minute and this
# script captures them (the terminal needs Screen Recording permission).
#   scripts/design-snapshots.sh [output dir]   default: design-review/screenshots
#   scripts/design-snapshots.sh --assets       regenerates Assets/AppIcon.icns and Assets/Brand
#   scripts/design-snapshots.sh --marketing [output dir]     product screenshots in US English. A draft in the
#       background (grey switches); with FOCUS=1 the final set, which takes the focus for about 25 seconds
#   scripts/design-snapshots.sh --interruptions [output dir]  a simulated night with outages and gaps
#   scripts/design-snapshots.sh --timeline | --presets [output dir]     the session timeline and Transfer Watch, or the presets
#   scripts/design-snapshots.sh --report [output dir]     the session report, menu and History; REVIEW_HISTORY=copy of a real history.json adds real data
#   scripts/design-snapshots.sh --redesign [output dir]   every view of 1.0.0 with simulated sessions; REVIEW_HISTORY adds real data
#   scripts/design-snapshots.sh --rules [output dir]      session rules, battery and recovery (1.1.0)
#   scripts/design-snapshots.sh --tasks [output dir]      a session that follows a command (1.2.0)
#   scripts/design-snapshots.sh --first [output dir]      the welcome window, the kinds of sessions and first reports (1.2.0)
#   scripts/design-snapshots.sh --demo [output dir]       the frames of docs/images/demo.gif
#   REVIEW_QUIET=1 captures the windows in the background, without taking the focus
#   REVIEW_OFFSCREEN=1 draws the views without capturing windows: no focus needed, works with a locked screen
#   scripts/design-snapshots.sh --performance [output dir]   CPU of the Statistics window, open and closed
set -eu
cd "$(dirname "$0")/.."
swift build --product DesignSnapshots
BIN="$(swift build --show-bin-path)/DesignSnapshots"
if [ "${1:-}" = "--assets" ]; then exec "$BIN" assets "$(pwd)/Assets"; fi
MODE=screens; BACKGROUND=""; [ "${REVIEW_OFFSCREEN:-}${REVIEW_QUIET:-}" = "" ] || BACKGROUND=-g
if [ "${1:-}" = "--marketing" ]; then MODE=marketing; [ "${FOCUS:-}" = 1 ] || BACKGROUND=-g; shift; fi
if [ "${1:-}" = "--interruptions" ]; then MODE=interruptions; shift; fi
if [ "${1:-}" = "--presets" ]; then MODE=presets; shift; fi
if [ "${1:-}" = "--timeline" ]; then MODE=timeline; shift; fi
if [ "${1:-}" = "--report" ]; then MODE=report; shift; fi
if [ "${1:-}" = "--redesign" ]; then MODE=redesign; shift; fi
if [ "${1:-}" = "--tasks" ]; then MODE=tasks; shift; fi
if [ "${1:-}" = "--first" ]; then MODE=first; shift; fi
if [ "${1:-}" = "--rules" ]; then MODE=rules; shift; fi
if [ "${1:-}" = "--demo" ]; then MODE=demo; shift; fi
if [ "${1:-}" = "--performance" ]; then MODE=performance; shift; fi
OUT="${1:-design-review/screenshots}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
APP="$(mktemp -d)/DesignSnapshots.app"   # left for the system to clean up
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/DesignSnapshots"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>DesignSnapshots</string>
<key>CFBundleIdentifier</key><string>online.awakeand.design-snapshots</string>
<key>CFBundlePackageType</key><string>APPL</string>
$([ -z "$BACKGROUND" ] || echo '<key>LSUIElement</key><true/>')
</dict></plist>
PLIST
codesign --force --sign - "$APP" >/dev/null 2>&1
open -W -n $BACKGROUND --env REVIEW_MODE="$MODE" --env REVIEW_FOCUS="${FOCUS:-0}" --env REVIEW_OFFSCREEN="${REVIEW_OFFSCREEN:-0}" --env REVIEW_HISTORY="${REVIEW_HISTORY:-/dev/null}" --env REVIEW_QUIET="${REVIEW_QUIET:-0}" --env REVIEW_OUTPUT="$OUT" "$APP" &
TICKS=0
while kill -0 $! 2>/dev/null; do
    TICKS=$((TICKS + 1))
    if [ "$TICKS" -gt 1500 ]; then
        pkill -f "$APP/Contents/MacOS/DesignSnapshots" || true
        echo "Timed out" >&2
        exit 1
    fi
    for request in "${OUT:?}"/*.request; do
        [ -e "$request" ] || continue
        screencapture -x -o -l"$(cat "$request")" "${request%.request}.png" || true
        rm -f "${request:?}"
    done
    sleep 0.1
done
if [ "$MODE" = performance ]; then cat "$OUT/performance.txt"; else echo "Screenshots in $OUT"; fi
