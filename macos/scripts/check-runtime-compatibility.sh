#!/bin/bash
# Catch what would stop Blyp from starting on macOS 15, its oldest system.
set -euo pipefail
APP="${1:?Usage: check-runtime-compatibility.sh /path/to/Blyp.app}"
BINARY="$APP/Contents/MacOS/Blyp"
[ -f "$BINARY" ] || { echo "Missing Blyp executable: $BINARY" >&2; exit 1; }
fail() { echo "$1" >&2; exit 1; }

[ "$(plutil -extract LSMinimumSystemVersion raw "$APP/Contents/Info.plist")" = 15.0 ] || fail "LSMinimumSystemVersion isn't 15.0"
xcrun vtool -show-build "$BINARY" | grep -E '^ *minos 15\.0$' >/dev/null || fail "the executable isn't built for macOS 15.0"

IMPORTS="$(xcrun nm -u -m "$BINARY")"
# The macOS 26 startup regression from Swift Collections 1.7 (#11).
if printf '%s\n' "$IMPORTS" | grep -E '[[:space:]]_swift_initBorrow([[:space:]]|$)'; then
    fail "Unsupported Swift 6.4 runtime import: swift_initBorrow"
fi
# Only macOS 26 has these; a strong import would stop the app at launch.
for name in NSGlassEffectView installedSource; do
    lines=$(printf '%s\n' "$IMPORTS" | grep "$name") || fail "$name is missing: macOS 26 lost its own path"
    if printf '%s\n' "$lines" | grep -v ' weak external '; then fail "$name must be a weak import"; fi
done
echo "macOS 15 runtime check passed"
