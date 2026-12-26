#!/bin/bash
# Finishes a release on the maintainer's Mac, where the signing certificate and the update key are kept.
#   1. Push a tag like v1.0.0. CI builds the app and makes a draft release, which nobody else can see.
#   2. scripts/publish-release.sh 1.0.0            signs the draft's app and saves everything in a new folder to check
#   3. scripts/publish-release.sh 1.0.0 --publish  the same, then uploads it and makes the release public
# Installed copies offer the update from then on.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:?usage: scripts/publish-release.sh <version> [--publish]}"
NAME="$(plutil -extract CFBundleExecutable raw Resources/Info.plist)"
REPO="$(plutil -extract SUFeedURL raw Resources/Info.plist | cut -d/ -f4,5)"
CERT="AuxBay Local Signing"
fail() { echo "$1" >&2; exit 1; }

swift package --disable-keychain resolve >&2 # gets Sparkle's tools
KEY="$(.build/artifacts/sparkle/Sparkle/bin/generate_keys -p)" || fail "No update key in the login keychain. Restore it from the backup."
security find-identity -v -p codesigning | grep -q "\"$CERT\"" || fail "No \"$CERT\" certificate. Restore it from the backup."
[ "$(gh release view "v$VERSION" -R "$REPO" --json isDraft --jq .isDraft)" = true ] || fail "v$VERSION isn't a draft release."

mkdir -p build
OUT="$(mktemp -d "$PWD/build/release-$VERSION-XXXX")"
gh release download "v$VERSION" -R "$REPO" -p "$NAME.zip" -D "$OUT/draft"
ditto -x -k "$OUT/draft/$NAME.zip" "$OUT/signed"
APP="$OUT/signed/$NAME/$NAME.app"
value() { plutil -extract "$1" raw "$APP/Contents/Info.plist"; }
[ "$(value CFBundleVersion)" = "$VERSION" ] || fail "The draft's app is version $(value CFBundleVersion), not $VERSION."
[ "$(value SUPublicEDKey)" = "$KEY" ] || fail "The app expects another update key than the one in the keychain."

scripts/sign-app.sh "$APP" "$CERT"
ditto -c -k --keepParent "$OUT/signed/$NAME" "$OUT/$NAME.zip"
scripts/make-appcast.sh "$VERSION" "$OUT/$NAME.zip" "https://github.com/$REPO/releases/download/v$VERSION/$NAME.zip" \
  "https://github.com/$REPO/releases/tag/v$VERSION" > "$OUT/appcast.xml"
if grep -raoE '/Users/[A-Za-z0-9._-]+' "$OUT/signed" "$OUT/appcast.xml" | grep -v '/Users/runner'; then fail "Home folder path found."; fi
cat "$OUT/appcast.xml"

if [ "${2:-}" = "--publish" ]; then
  gh release upload "v$VERSION" "$OUT/$NAME.zip" "$OUT/appcast.xml" -R "$REPO" --clobber
  gh release edit "v$VERSION" -R "$REPO" --draft=false --latest
  echo "Published: https://github.com/$REPO/releases/tag/v$VERSION"
else
  echo "Not published yet. Check $OUT, then run: scripts/publish-release.sh $VERSION --publish"
fi
