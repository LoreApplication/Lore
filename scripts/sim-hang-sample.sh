#!/usr/bin/env bash
# Diagnostic for a simulator app whose main thread stops answering (Launch 1.1: the iPhone 15 Pro
# Max tab.profile freeze in InvitedFriendJourneyTests). Runs beside the tests on the runner.
#
# The fake server's hang watchdog (FakeHangWatchdog) writes <test dir>/hang-active while the main
# thread has been blocked for over 5 s, and removes it when the main thread answers again. When
# that file stays for MIN_BLOCKED seconds (default 20), this takes a `sample` of the app process
# (all threads, main thread included) into <test dir>/hang-sample-<n>.txt, at most MAX_SAMPLES
# times per hang. Nothing here changes the test result: it only adds files to the results.
#
#   scripts/sim-hang-sample.sh <results dir>     # loop until killed
set -uo pipefail
out="${1:?results dir}"
min_blocked="${MIN_BLOCKED:-20}"
max_samples="${MAX_SAMPLES:-2}"
mkdir -p "$out"

app_pid() {
  # The app runs as a host process of the simulator runtime.
  pgrep -x LoreApp 2>/dev/null | head -1
}

while true; do
  while IFS= read -r marker; do
    dir=$(dirname "$marker")
    now=$(date +%s)
    since=$(stat -f %m "$marker" 2>/dev/null || echo "$now")
    [ $((now - since)) -ge "$min_blocked" ] || continue
    count=$(ls "$dir"/hang-sample-*.txt 2>/dev/null | wc -l | tr -d ' ')
    [ "$count" -lt "$max_samples" ] || continue
    # Don't sample the same hang twice within 30 s.
    last=$(ls -t "$dir"/hang-sample-*.txt 2>/dev/null | head -1)
    if [ -n "$last" ]; then
      lastm=$(stat -f %m "$last" 2>/dev/null || echo 0)
      [ $((now - lastm)) -ge 30 ] || continue
    fi
    pid=$(app_pid)
    file="$dir/hang-sample-$((count + 1)).txt"
    if [ -n "$pid" ]; then
      echo "sim-hang-sample: main thread blocked over ${min_blocked} s in $dir; sampling pid $pid"
      sample "$pid" 3 -file "$file" >/dev/null 2>&1 || echo "sample failed" >> "$file"
    else
      echo "sim-hang-sample: LoreApp process not found" >> "$file"
    fi
  done < <(find "$out" -name hang-active -type f 2>/dev/null)
  sleep 3
done
