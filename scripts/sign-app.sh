#!/bin/bash
# Signs an app built by build-app.sh, from the inside out (Sparkle's parts, then the app).
# Usage: scripts/sign-app.sh path/to/App.app [identity]
# Uses the local self-signed identity if it exists (scripts/create-signing-cert.sh), so macOS remembers permissions
# across builds and updates. Otherwise falls back to an ad-hoc signature.
# (The identity keeps its original name after a rename, so existing certificates keep working.)
set -euo pipefail
APP="$1"
IDENTITY="${2:-AuxBay Local Signing}"
if [ $# -lt 2 ] && ! security find-identity -p codesigning 2>/dev/null | grep -q "$IDENTITY"; then IDENTITY="-"; fi
sign() { codesign --force ${CODESIGN_KEYCHAIN:+--keychain "$CODESIGN_KEYCHAIN"} --sign "$IDENTITY" "$1"; }
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
sign "$SPARKLE/Versions/B/Autoupdate"
sign "$SPARKLE/Versions/B/Updater.app"
sign "$SPARKLE"
sign "$APP"
codesign --verify --deep --strict "$APP"
