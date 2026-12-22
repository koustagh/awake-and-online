#!/bin/bash
# Resource use of the release app per module, from the kernel's per-process
# counters (no admin rights). Runs one isolated copy per configuration, with its
# own bundle ID, settings and history: six extra menu bar icons appear meanwhile.
# "Connectivity" contacts the Apple preset. Mouse Jiggler moves the pointer only
# if this terminal has Accessibility permission.
#   scripts/benchmark.sh [minutes] [app]     default: 10 minutes, build/AwakeAndOnline.app
set -euo pipefail
cd "$(dirname "$0")/.."
MINUTES="${1:-10}"; APP="${2:-build/AwakeAndOnline.app}"; WORK="$(mktemp -d)"; PIDS=()
cleanup() {
    [ ${#PIDS[@]} -eq 0 ] || kill "${PIDS[@]}" 2>/dev/null || true
    sleep 1
    for n in none keepawake mouse connectivity network all; do defaults delete "online.awakeand.bench.$n" 2>/dev/null || true; done
}
trap cleanup EXIT
cat > "$WORK/usage.c" <<'C'
#include <libproc.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/resource.h>
int main(int c, char **v) {
    struct rusage_info_v6 r; mach_timebase_info_data_t t; mach_timebase_info(&t);
    if (c < 2 || proc_pid_rusage(atoi(v[1]), RUSAGE_INFO_V6, (rusage_info_t *)&r)) return 1;
    printf("%f %llu %llu %f %f %f\n", (double)(r.ri_user_time + r.ri_system_time) * t.numer / t.denom / 1e9,
           r.ri_pkg_idle_wkups, r.ri_interrupt_wkups, r.ri_energy_nj / 1e6, r.ri_phys_footprint / 1048576.0, r.ri_logical_writes / 1024.0);
}
C
cc -O2 -o "$WORK/usage" "$WORK/usage.c"
NAMES=(none keepawake mouse connectivity network all)
KEYS=("" keepAwakeEnabled jigglerEnabled probeEnabled networkMonitorEnabled "")
for i in "${!NAMES[@]}"; do
    n="${NAMES[$i]}"; copy="$WORK/$n.app"; json="{"
    for k in keepAwakeEnabled jigglerEnabled probeEnabled networkMonitorEnabled; do
        on=false; if [ "$n" = all ] || [ "$k" = "${KEYS[$i]}" ]; then on=true; fi
        json+="\"$k\":$on,"
    done
    if [ "$n" = all ]; then json+='"transferWatchUpload":true,"transferWatchDownload":true,'; fi
    # An all-day schedule starts the session at launch without any UI.
    json+="\"schedule\":{\"enabled\":true,\"weekdays\":[1,2,3,4,5,6,7],\"startMinute\":0,\"stopMinute\":1439}}"
    cp -R "$APP" "$copy"
    plutil -replace CFBundleIdentifier -string "online.awakeand.bench.$n" "$copy/Contents/Info.plist"
    codesign --force --sign - "$copy" 2>/dev/null
    mkdir -p "$WORK/$n"
    CFFIXED_USER_HOME="$WORK/$n" "$copy/Contents/MacOS/AwakeAndOnline" -settings.v1 "<$(printf %s "$json" | xxd -p | tr -d '\n')>" \
        -welcome.shown YES -schedule.handledWindowStart none >/dev/null 2>&1 &
    PIDS+=($!)
done
sleep 20   # let launch work finish
for i in "${!NAMES[@]}"; do "$WORK/usage" "${PIDS[$i]}" > "$WORK/${NAMES[$i]}.start"; done
SECONDS_TOTAL="$(python3 -c "print(int(float('$MINUTES') * 60))")"
sleep "$SECONDS_TOTAL"
printf '%-13s %8s %12s %12s %8s %9s %8s %9s\n' session "CPU %" "idle wk/s" "int. wk/s" mW "MB start" "MB end" "KB written"
for i in "${!NAMES[@]}"; do
    echo "${NAMES[$i]} $SECONDS_TOTAL $(cat "$WORK/${NAMES[$i]}.start") $("$WORK/usage" "${PIDS[$i]}")"
done | awk '{ printf "%-13s %8.3f %12.2f %12.2f %8.3f %9.1f %8.1f %9.0f\n", $1, ($9-$3)/$2*100, ($10-$4)/$2, ($11-$5)/$2, ($12-$6)/$2, $7, $13, $14-$8 }'
