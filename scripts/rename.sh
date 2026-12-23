#!/bin/bash
# Renames the app everywhere in the repo in one step.
# Usage: scripts/rename.sh NewName [bundle.id]   (bundle id defaults to io.github.ocorvus.<newname>)
#
# Changes the Swift package/target and its folder, Info.plist, docs, scripts and CI.
# Kept as is: LICENSE, the local signing certificate name ("AuxBay Local Signing") so existing
# certificates keep working, and the GitHub repo name (rename that on GitHub, then update links).
# Note: a new bundle id means macOS asks for audio permission again and saved settings start fresh.
set -euo pipefail
cd "$(dirname "$0")/.."
NEW="${1:?usage: scripts/rename.sh NewName [bundle.id]}"
OLD="$(plutil -extract CFBundleExecutable raw Resources/Info.plist 2>/dev/null || sed -n 's:.*<key>CFBundleExecutable</key><string>\(.*\)</string>.*:\1:p' Resources/Info.plist)"
OLD_ID="$(sed -n 's:.*<key>CFBundleIdentifier</key><string>\(.*\)</string>.*:\1:p' Resources/Info.plist)"
LOWER="$(echo "$NEW" | tr '[:upper:]' '[:lower:]')"
NEW_ID="${2:-io.github.ocorvus.$LOWER}"
[ "$OLD" = "$NEW" ] && { echo "Already named $NEW"; exit 0; }

git ls-files -z | while IFS= read -r -d '' f; do
  case "$f" in LICENSE|scripts/rename.sh|scripts/create-signing-cert.sh) continue ;; esac
  grep -Iq . "$f" 2>/dev/null || continue  # skip binary files
  grep -q -e "$OLD" -e "$OLD_ID" "$f" || continue
  perl -pi -e "s/\Q$OLD_ID\E/$NEW_ID/g; s/\Q$OLD Local Signing\E/__SIGNING__/g; s/\Q$OLD\E/$NEW/g; s/__SIGNING__/$OLD Local Signing/g" "$f"
  echo "updated $f"
done
[ -d "Sources/$OLD" ] && git mv "Sources/$OLD" "Sources/$NEW"
echo "Renamed $OLD -> $NEW ($NEW_ID). Build with scripts/build-app.sh, then delete /Applications/$OLD.app."
