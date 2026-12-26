#!/bin/bash
# Make and publish a Blyp release. Runs on an Apple Silicon Mac.
#
#   scripts/release.sh 1.0.1      set the version, test, build, and make build/release/Blyp-1.0.1.dmg
#   scripts/release.sh 1.1.0-beta.1   the same for a beta, which GitHub shows as a pre-release
#   scripts/release.sh publish    tag, push and create the GitHub release from that DMG
#
# First write what changed under "## 1.0.1" in CHANGELOG.md and commit everything.
# The app is signed with the self-signed "Blyp Release" certificate (docs/signing.md), pinned by
# its SHA-1 in scripts/release-certificate.sha1. Anything else, ad hoc included, stops the release.
set -euo pipefail
cd "$(dirname "$0")/.."

REPO=hieuhuynhcao/blyp
OUT=build/release
PROJECT=macos/TypeTide.xcodeproj
PBX=$PROJECT/project.pbxproj

die() { echo "error: $*" >&2; exit 1; }
[ -z "$(git status --porcelain)" ] || die "commit your changes first"
CERT=$(cat scripts/release-certificate.sha1 2>/dev/null | tr -d '[:space:]' | tr a-f A-F) || true
[[ $CERT =~ ^[0-9A-F]{40}$ ]] || die "scripts/release-certificate.sha1 is missing; see docs/signing.md"
security find-identity -p codesigning | grep -F "$CERT" >/dev/null || die "the Blyp Release certificate isn't in the keychain; see docs/signing.md"

# The designated requirement is what macOS remembers permissions by: it must name this certificate and no cdhash.
check_signature() {
    local expected="designated => identifier \"com.hansel.blyp\" and certificate leaf = H\"$(echo "$CERT" | tr A-F a-f)\""
    local actual; actual=$(codesign -d -r- "$1" 2>/dev/null | sed -n 's/^#* *\(designated => .*\)/\1/p')
    codesign --verify --strict "$1" || { echo "error: invalid signature" >&2; return 1; }
    [ "$actual" = "$expected" ] || { echo "error: wrong certificate: $actual" >&2; return 1; }
    codesign -dv "$1" 2>&1 | grep 'flags=.*runtime' >/dev/null || { echo "error: no Hardened Runtime" >&2; return 1; }
}
# Checks the app as users get it, inside the disk image.
check_dmg() {
    local volume result=0; volume=$(mktemp -d)
    hdiutil attach -quiet -readonly -nobrowse -mountpoint "$volume" "$1"
    check_signature "$volume/Blyp.app" && cmp LICENSE "$volume/LICENSE" && cmp LICENSE "$volume/Blyp.app/Contents/Resources/LICENSE" || result=1
    hdiutil detach -quiet "$volume"
    return $result
}
notes() { awk -v v="## $1" '$0 == v {on=1; next} /^## / {on=0} on' CHANGELOG.md; }

if [ "${1:-}" = publish ]; then
    [ -f $OUT/version ] || die "build a release first"
    VERSION=$(cat $OUT/version)
    [ "$(cat $OUT/commit)" = "$(git rev-parse HEAD)" ] || die "the code changed since $VERSION was built; build it again"
    check_dmg "$OUT/Blyp-$VERSION.dmg"
    git tag "v$VERSION"
    git push origin HEAD "v$VERSION"
    { notes "$VERSION"; printf '\n---\n'; cat docs/install.md; } > $OUT/notes.md
    # A pre-release is never the latest one, so the app doesn't announce it.
    KIND=(--latest); [[ $VERSION == *-* ]] && KIND=(--prerelease --latest=false)
    gh release create "v$VERSION" "$OUT/Blyp-$VERSION.dmg" --repo $REPO --title "Blyp $VERSION" --notes-file $OUT/notes.md "${KIND[@]}"
    exit
fi

VERSION=${1:-}
[[ $VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+(-beta\.[0-9]+)?$ ]] || die "usage: scripts/release.sh 1.0.1 | publish"
[ -n "$(notes "$VERSION" | tr -d '[:space:]')" ] || die "CHANGELOG.md has no notes under '## $VERSION'"
git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null && die "v$VERSION already exists"

BUILD=$(sed -n 's/.*CURRENT_PROJECT_VERSION = \([0-9]*\);.*/\1/p' $PBX | head -1)
sed -i '' -E "s/MARKETING_VERSION = [^;]+;/MARKETING_VERSION = $VERSION;/; s/CURRENT_PROJECT_VERSION = [0-9]+;/CURRENT_PROJECT_VERSION = $((BUILD + 1));/" $PBX
trap 'git checkout -q -- $PBX; echo "stopped; the version was put back" >&2' ERR

rm -rf $OUT && mkdir -p $OUT
echo "testing…"
xcodebuild -project $PROJECT -scheme TypeTide -configuration Debug -destination 'platform=macOS' \
    -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY= test > $OUT/test.log 2>&1
echo "building…"
xcodebuild -project $PROJECT -scheme TypeTide -configuration Release -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath build/AdHoc CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build > $OUT/build.log 2>&1

# Packed outside Documents: Finder attributes added there would break the signature.
STAGE=$(mktemp -d)
APP=$STAGE/dmg/Blyp.app
ditto --norsrc --noextattr --noacl build/AdHoc/Build/Products/Release/Blyp.app $APP
codesign --force --options runtime --timestamp=none --entitlements macos/TypeTide/TypeTide.entitlements --sign "$CERT" $APP
check_signature $APP
[ "$(plutil -extract CFBundleShortVersionString raw $APP/Contents/Info.plist)" = "$VERSION" ]
macos/scripts/check-runtime-compatibility.sh $APP
ln -s /Applications $STAGE/dmg/Applications
cp LICENSE $STAGE/dmg/LICENSE
hdiutil create -quiet -volname "Blyp $VERSION" -srcfolder $STAGE/dmg -fs HFS+ -format UDZO $STAGE/Blyp.dmg
check_dmg $STAGE/Blyp.dmg
cp $STAGE/Blyp.dmg $OUT/Blyp-$VERSION.dmg
rm -rf $STAGE

[ -z "$(git status --porcelain)" ] || git commit -qam "Version $VERSION"
trap - ERR
echo "$VERSION" > $OUT/version
git rev-parse HEAD > $OUT/commit
echo "ready: $OUT/Blyp-$VERSION.dmg. Try it, then run: scripts/release.sh publish"
