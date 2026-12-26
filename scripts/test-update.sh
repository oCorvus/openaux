#!/bin/bash
# Tests updating for real: installs a test copy (own name and bundle ID), offers it a newer version from a local
# server, and checks that it updates itself and reopens. The real app, its settings and the real keys aren't touched.
# It signs with a throwaway certificate this Mac doesn't trust, like the real one on anyone else's Mac.
# Usage: scripts/test-update.sh [--keep]
#   --keep  waits for Return before updating, and leaves the updated copy installed, to check that permissions survive
set -euo pipefail
cd "$(dirname "$0")/.."
NAME="$(plutil -extract CFBundleExecutable raw Resources/Info.plist)"
ID="$(plutil -extract CFBundleIdentifier raw Resources/Info.plist).updatetest"
INSTALLED="/Applications/$NAME Update Test.app"
[ -e "$INSTALLED" ] && { echo "$INSTALLED is left from an earlier test. Quit it and move it to the Trash first."; exit 1; }
WORK="$(mktemp -d)"
KEYCHAIN="$WORK/test.keychain-db"
PORT=8765
SERVER=""
KEEP=""
running() { pgrep -f "$INSTALLED/Contents/MacOS/$NAME" || true; }
cleanup() {
  set +e
  [ -n "$SERVER" ] && kill "$SERVER" 2>/dev/null
  if [ -z "$KEEP" ]; then
    for p in $(running); do kill "$p"; done
    rm -rf "${INSTALLED:?}"
    defaults delete "$ID" 2>/dev/null
    rm -rf "${HOME:?}/Library/Caches/${ID:?}" "${HOME:?}/Library/HTTPStorages/${ID:?}"
  fi
  security delete-keychain "$KEYCHAIN" 2>/dev/null
  [ -n "${KEYCHAINS+x}" ] && [ ${#KEYCHAINS[@]} -gt 0 ] && security list-keychains -d user -s "${KEYCHAINS[@]}"
  rm -rf "${WORK:?}"
}
trap cleanup EXIT

scripts/build-app.sh --update-test
BUILT="$PWD/build/update-test/$NAME.app"

# Throwaway certificate and update key.
cat > "$WORK/cert.cfg" <<CFG
[req]
distinguished_name = dn
prompt = no
[dn]
CN = Update Test
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CFG
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 2 -keyout "$WORK/key.pem" -out "$WORK/cert.pem" \
  -config "$WORK/cert.cfg" -extensions ext 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -out "$WORK/id.p12" -passout pass:test -name "Update Test"
security create-keychain -p test "$KEYCHAIN"
security unlock-keychain -p test "$KEYCHAIN"
# codesign only finds certificates in keychains on this list. Deleting the keychain takes it off again.
KEYCHAINS=()
while IFS= read -r k; do KEYCHAINS+=("$k"); done < <(security list-keychains -d user | sed 's/^ *"//; s/"$//' | grep -vF "$KEYCHAIN")
security list-keychains -d user -s ${KEYCHAINS[@]+"${KEYCHAINS[@]}"} "$KEYCHAIN"
security import "$WORK/id.p12" -k "$KEYCHAIN" -P test -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k test "$KEYCHAIN" >/dev/null
security find-identity -p codesigning "$KEYCHAIN" | grep -q "Update Test" || { echo "The throwaway certificate didn't load."; exit 1; }
cat > "$WORK/key.swift" <<'SWIFT'
import CryptoKit
import Foundation
let key = Curve25519.Signing.PrivateKey()
print(key.rawRepresentation.base64EncodedString(), key.publicKey.rawRepresentation.base64EncodedString())
SWIFT
read -r PRIVATE PUBLIC < <(swift "$WORK/key.swift")
printf '%s' "$PRIVATE" > "$WORK/update.key"

make_copy() { # version, destination
  mkdir -p "$(dirname "$2")"
  ditto "$BUILT" "$2"
  local plist="$2/Contents/Info.plist"
  plutil -replace CFBundleIdentifier -string "$ID" "$plist"
  plutil -replace CFBundleVersion -string "$1" "$plist"
  plutil -replace CFBundleShortVersionString -string "$1" "$plist"
  plutil -replace SUFeedURL -string "http://localhost:$PORT/appcast.xml" "$plist"
  plutil -replace SUPublicEDKey -string "$PUBLIC" "$plist"
  plutil -replace NSAppTransportSecurity -json '{"NSAllowsLocalNetworking":true}' "$plist"
  # Notes for both test versions; the 9.0.0 copy should offer only those of 9.0.1.
  python3 - "$2/Contents/Resources/WhatsNew.json" <<'PY'
import json, sys
notes = [{"title": "Test", "text": "It's \"new\" & <improved>."}]
json.dump({v: {"en": notes} for v in ("9.0.0", "9.0.1")}, open(sys.argv[1], "w"))
PY
  CODESIGN_KEYCHAIN="$KEYCHAIN" scripts/sign-app.sh "$2" "Update Test"
}
make_copy 9.0.0 "$INSTALLED"
# How macOS recognizes the app it gave permissions to.
SAME_APP="$(codesign -d --requirements - "$INSTALLED" 2>/dev/null | sed 's/^designated => //')"
make_copy 9.0.1 "$WORK/$NAME/$NAME Update Test.app"
mkdir "$WORK/www"
ditto -c -k --keepParent "$WORK/$NAME" "$WORK/www/update.zip"
scripts/make-appcast.sh 9.0.1 "$WORK/www/update.zip" "http://localhost:$PORT/update.zip" "http://localhost:$PORT/" \
  --ed-key-file "$WORK/update.key" > "$WORK/www/appcast.xml"

defaults write "$ID" keepChosenOutput -bool false # leaves the Mac's output alone
serve() { python3 -m http.server "$PORT" --bind localhost --directory "$WORK/www" >"$WORK/server.log" 2>&1 & SERVER=$!; }
if [ "${1:-}" = "--keep" ]; then
  open "$INSTALLED" # finds no server yet, so it stays at 9.0.0
  read -r -p "Give the test copy its permissions, then press Return to update it. "
  serve; sleep 1
  for p in $(running); do kill "$p"; done; sleep 2
else
  serve; sleep 1
fi
open "$INSTALLED"
before=""
for _ in $(seq 1 100); do before="$(running)"; [ -n "$before" ] && break; sleep 0.1; done
[ -n "$before" ] || { echo "FAIL: the test copy didn't open."; exit 1; }
echo "Test copy 9.0.0 is running (process $before). It installs 9.0.1 by itself."
for _ in $(seq 1 60); do
  now="$(running)"
  version="$(plutil -extract CFBundleVersion raw "$INSTALLED/Contents/Info.plist" 2>/dev/null || true)"
  if [ "$version" = 9.0.1 ] && [ -n "$now" ] && [ "$now" != "$before" ]; then
    codesign --verify --deep --strict "$INSTALLED"
    codesign --verify -R="$SAME_APP" "$INSTALLED" || { echo "FAIL: macOS sees another app, so permissions would be lost."; exit 1; }
    for _ in $(seq 1 50); do unread="$(defaults read "$ID" whatsNewUnread 2>/dev/null || true)"; [ "$unread" = 1 ] && break; sleep 0.2; done
    [ "$unread" = 1 ] || { echo "FAIL: no What's New after updating."; exit 1; }
    offered="$(defaults read "$ID" offeredNotes 2>/dev/null || true)"
    [ "$offered" = 9.0.1 ] || { echo "FAIL: notes offered before updating: '$offered', not '9.0.1'."; exit 1; }
    echo "PASS: showed the notes of 9.0.1 before and after updating."
    echo "PASS: updated to 9.0.1 and reopened (process $now)."
    [ "${1:-}" = "--keep" ] && KEEP=1
    exit 0
  fi
  sleep 1
done
echo "FAIL: no update after 60 seconds."
cat "$WORK/server.log"
/usr/bin/log show --last 2m --style compact \
  --predicate 'subsystem CONTAINS "Sparkle" OR process == "Autoupdate" OR eventMessage CONTAINS "Updates are off"' | tail -40
exit 1
