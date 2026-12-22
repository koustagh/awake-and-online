#!/bin/bash
# Everything that can be checked without an Apple account. Nothing is uploaded.
#   scripts/check.sh             unit tests, release bundle
#   scripts/check.sh sanitizers  unit tests with the thread and address sanitizers
#   scripts/check.sh all         both, and the crash recovery test
set -uo pipefail
cd "$(dirname "$0")/.."
LOGS="$(mktemp -d)"; FAILED=0; REPORT=""
run() {      # name, command…
    local name="$1" log="$LOGS/${1//[^a-zA-Z]/-}.log" start=$SECONDS code; shift
    echo "== $name"; "$@" > "$log" 2>&1; code=$?
    if [ "$code" = 0 ]; then REPORT="${REPORT}PASS  $name ($((SECONDS - start)) s)"$'\n'
    else FAILED=1; REPORT="${REPORT}FAIL  $name: $log"$'\n'; tail -n 25 "$log"; fi
}
app() { run "Unit tests" scripts/test.sh; run "App bundle" scripts/build-app.sh; }
sanitizers() {
    run "Thread sanitizer" scripts/test.sh --sanitize=thread --scratch-path .build/thread
    run "Address sanitizer" scripts/test.sh --sanitize=address --scratch-path .build/address
}
case "${1:-app}" in
app) app ;;
sanitizers) sanitizers ;;
all) app; run "Crash recovery" scripts/test-recovery.sh; sanitizers ;;
*) sed -n '2,5s/^# \{0,1\}//p' "$0"; exit 2 ;;
esac
printf '\n%s' "$REPORT"
exit $FAILED
