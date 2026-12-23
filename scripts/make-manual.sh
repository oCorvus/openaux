#!/bin/bash
# Renders the manual to PDF: docs/manual/manual.html -> UserManual.pdf, manual-<lang>.html -> UserManual-<lang>.pdf.
# Run after changing the manual or the screenshots. Usage: scripts/make-manual.sh [output folder]
# Needs Chrome or Chromium 131+ (set CHROME=/path/to/it if it isn't found) and, for the final look, the Inter font.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-docs/manual}"; mkdir -p "$OUT"
for c in "${CHROME:-}" "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
         /Applications/Chromium.app/Contents/MacOS/Chromium /opt/pw-browsers/chromium \
         "$(command -v chromium || true)" "$(command -v google-chrome || true)"; do
  [ -n "$c" ] && [ -x "$c" ] && [ ! -d "$c" ] && { BROWSER="$c"; break; }
done
[ -n "${BROWSER:-}" ] || { echo "Chrome or Chromium not found; set CHROME=/path/to/it"; exit 1; }
PROFILE="$(mktemp -d)"; trap 'rm -rf "$PROFILE"' EXIT  # never touches your own browser profile
for page in docs/manual/manual*.html docs/manual/install.html; do
  name="$(basename "$page" .html)"; pdf="$OUT/UserManual${name#manual}.pdf"
  [ "$name" = install ] && pdf="$OUT/InstallationInstructions.pdf"  # goes next to the app in the download
  "$BROWSER" --headless --no-sandbox --disable-gpu --no-first-run --user-data-dir="$PROFILE" \
    --no-pdf-header-footer --print-to-pdf="$pdf" "file://$PWD/$page" 2>/dev/null
  [ -s "$pdf" ] && echo "$pdf"
done
