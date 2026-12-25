#!/bin/bash
# Measure a BENCHMARK Release build: measure.sh /path/to/App.app  (about 2 min; the first 60 s is settling)
# Opens and closes the popup by itself. Needs no Accessibility permission.
set -euo pipefail
APP="${1:?Usage: measure.sh /path/to/App.app}"
BIN="$APP/Contents/MacOS/$(defaults read "$(cd "$APP" && pwd)/Contents/Info" CFBundleExecutable)"
LOG="$(mktemp)"
BENCHMARK_LOG="$LOG" "$BIN" -hasCompletedFirstLaunch YES >/dev/null 2>&1 &
PID=$!
trap 'kill $PID 2>/dev/null || true' EXIT
mem() { footprint "$PID" | sed -nE 's/.*Footprint: ([0-9.]+ [KMG]B).*/\1/p' | head -1; }
cpu() { ps -o time= -p "$PID" | tr -d ' '; }
wait_for() { for _ in $(seq 480); do grep -q "^$1" "$LOG" && return; kill -0 $PID; sleep 0.25; done; echo "timeout: $1" >&2; exit 1; }
sleep 50; C0=$(cpu)
wait_for idle;     echo "cpu time over last ~10s idle: $C0 -> $(cpu)"; echo "idle:            $(mem)"
wait_for popup;    sleep 1; echo "popup open:      $(mem)"
wait_for cycles10; echo "after 10 cycles: $(mem)"
wait_for cycles50; echo "after 50 cycles: $(mem)"
wait_for stream;   grep -E '^(open|stream)' "$LOG"
wait_for "settings1 "; echo "after 1 Settings:  $(mem)"
wait_for settings10;   echo "after 10 Settings: $(mem)"
wait_for done; grep '^settings' "$LOG"; leaks "$PID" 2>&1 | grep 'leaks for' || true
echo "app size:        $(du -sm "$APP" | cut -f1) MB"
