#!/bin/bash
# Pictures of the popup, icon and Settings from a Debug build: screenshots.sh /path/to/Debug/Blyp.app folder [--macos15]
set -euo pipefail
BIN="${1:?Usage: screenshots.sh /path/to/Blyp.app folder}/Contents/MacOS/Blyp"
OUT="${2:?missing folder}"; mkdir -p "$OUT"
EXTRA="${3:-}"
LOG="$(mktemp)"
shot() {
    local name=$1 region; shift
    : > "$LOG"
    "$BIN" $EXTRA -hasCompletedFirstLaunch YES -isTypeTideEnabled NO -popupStyle glass "$@" > "$LOG" 2>/dev/null &
    local pid=$!
    for _ in $(seq 100); do grep -q REGION "$LOG" && break; sleep 0.1; done
    sleep 1.5
    region=$(awk '/REGION/{print $2}' "$LOG")
    [ -n "$region" ] || { echo "$name: the window didn't open" >&2; exit 1; }
    screencapture -x -R "$region" "$OUT/$name.png"
    [ -s "$OUT/$name.png" ] || { echo "$name: this machine can't take pictures" >&2; exit 1; }
    kill $pid; wait $pid 2>/dev/null || true
    echo "$name $region $(grep REDUCE_TRANSPARENCY "$LOG")"
}
for mode in light dark; do
    dark=; [ $mode = dark ] && dark=--dark
    shot popup-colors-$mode --demo rich --backdrop colors $dark
    shot popup-white-$mode --demo short --backdrop white $dark
    shot popup-black-$mode --demo short --backdrop black $dark
    shot icon-$mode --demo icon --backdrop colors $dark
    shot settings-general-$mode --demo settings --section general $dark
    shot settings-appearance-$mode --demo settings --section appearance $dark
    shot settings-llms-$mode --demo settings --section llms $dark
done
