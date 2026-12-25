#!/bin/bash
# Opens Blyp and fails if it quits within 10 seconds.
set -euo pipefail
APP="${1:?Usage: check-launch.sh /path/to/Blyp.app}"
LOG="$(mktemp)"
codesign --verify --strict "$APP"
"$APP/Contents/MacOS/Blyp" > "$LOG" 2>&1 &
PID=$!
trap 'kill "$PID" 2>/dev/null || true' EXIT
for second in 1 2 3 4 5 6 7 8 9 10; do
    sleep 1
    if ! kill -0 "$PID" 2>/dev/null; then
        STATUS=0; wait "$PID" || STATUS=$?
        cat "$LOG"
        echo "Blyp quit after about $second s (status $STATUS)" >&2
        exit 1
    fi
done
echo "Blyp stayed open for 10 seconds"
