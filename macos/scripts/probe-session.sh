#!/bin/bash
# Does macOS give Blyp's hidden window a translation session? probe-session.sh /path/to/Debug/Blyp.app
# Alpha 0 is what Blyp uses; 0.01 is the fallback and 1 the control: if 1 fails too, this machine can't tell.
set -euo pipefail
BIN="${1:?Usage: probe-session.sh /path/to/Blyp.app}/Contents/MacOS/Blyp"
works() {
    local n
    for n in 1 2 3; do "$BIN" --macos15 --probe-session "$1" -hasCompletedFirstLaunch YES -isTypeTideEnabled NO 2>/dev/null || return 1; done
}
ZERO=no; works 0 && ZERO=yes
LOW=no;  works 0.01 && LOW=yes
FULL=no; works 1 && FULL=yes
echo "session received 3 times out of 3: alpha 0 = $ZERO, alpha 0.01 = $LOW, alpha 1 = $FULL"
[ $ZERO = yes ] && { echo "RESULT: works as Blyp uses it"; exit 0; }
[ $LOW = yes ] && { echo "RESULT: needs alpha 0.01"; exit 1; }
[ $FULL = yes ] && { echo "RESULT: only a visible window works"; exit 1; }
echo "RESULT: inconclusive, not a pass (see the language pack state above)"
exit 2
