#!/bin/bash
# Builds the app into ./build. The name comes from Resources/Info.plist (CFBundleExecutable).
# Usage: scripts/build-app.sh [--open | --install]
#   --open     launch the build from ./build
#   --install  copy to /Applications and launch from there (use this for "Open at login")
#   --demo     screenshot build with sample data (build/demo/, never installed; see scripts/screenshots.sh)
set -euo pipefail
cd "$(dirname "$0")/.."

NAME="$(plutil -extract CFBundleExecutable raw Resources/Info.plist)"

FLAGS=(-c release)
APP="build/$NAME.app"
if [ "${1:-}" = "--demo" ]; then
  FLAGS+=(-Xswiftc -DAUXBAY_DEMO --build-path .build-demo)
  APP="build/demo/$NAME.app"
fi
# UNIVERSAL=1 builds for Apple silicon and Intel (used for releases; needs full Xcode).
[ -n "${UNIVERSAL:-}" ] && FLAGS+=(--arch arm64 --arch x86_64)
swift build "${FLAGS[@]}"
BIN="$(swift build "${FLAGS[@]}" --show-bin-path)/$NAME"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$NAME"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [ "${1:-}" = "--demo" ]; then
  # Own bundle ID, so the demo never reads or writes the real app's saved settings.
  ID="$(plutil -extract CFBundleIdentifier raw Resources/Info.plist)"
  plutil -replace CFBundleIdentifier -string "$ID.demo" "$APP/Contents/Info.plist"
fi

# App icon: warm grey in Light Mode, charcoal in Dark Mode (follows the system appearance).
scripts/make-icon.sh "$APP/Contents/Resources" || echo "warning: app icon not generated"

# Languages: Resources/<language>.lproj holds the app's text, and each gets its own manual. macOS picks
# the language by itself, for the text and for More › User Manual. Render manuals with scripts/make-manual.sh.
for dir in Resources/*.lproj; do
  lang="$(basename "$dir" .lproj)"
  cp -R "$dir" "$APP/Contents/Resources/"
  [ "${1:-}" = "--demo" ] && continue  # the manuals' own screenshots come from the demo, so it can't need them
  manual="docs/manual/UserManual-$lang.pdf"
  [ "$lang" = en ] && manual="docs/manual/UserManual.pdf"
  cp "$manual" "$APP/Contents/Resources/$lang.lproj/$NAME User Manual.pdf"
done

# Sign with the local self-signed identity if it exists (scripts/create-signing-cert.sh), so macOS
# remembers permissions across rebuilds. Otherwise fall back to an ad-hoc signature.
# (The identity keeps its original name after a rename, so existing certificates keep working.)
IDENTITY="AuxBay Local Signing"
if security find-identity -p codesigning 2>/dev/null | grep -q "$IDENTITY"; then
  codesign --force --deep --sign "$IDENTITY" "$APP"
else
  codesign --force --deep --sign - "$APP"
fi

echo "Built $APP"
if [ "${1:-}" = "--install" ]; then
  pkill -x "$NAME" 2>/dev/null || true
  for _ in $(seq 1 50); do pgrep -x "$NAME" >/dev/null || break; sleep 0.1; done
  rm -rf "/Applications/$NAME.app"
  cp -R "$APP" "/Applications/$NAME.app"
  echo "Installed /Applications/$NAME.app"
  open "/Applications/$NAME.app"
elif [ "${1:-}" = "--open" ]; then
  pkill -x "$NAME" 2>/dev/null || true
  # Wait (up to 5s) for the old copy to fully quit, or `open` fails with error -600.
  for _ in $(seq 1 50); do pgrep -x "$NAME" >/dev/null || break; sleep 0.1; done
  open "$APP"
fi
