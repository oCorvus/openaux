#!/bin/bash
# Generates OpenAux's app icon into the given Resources folder.
# - AppIcon.icns (light) for every macOS version, via iconutil.
# - Assets.car from an Icon Composer AppIcon.icon with light and dark art, via actool from
#   Xcode 26+. This is how macOS 26 switches an app icon with Light/Dark Mode.
#   (Dark variants in a classic .appiconset are silently dropped by actool for Mac icons.)
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$1"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

swiftc -O scripts/make-icon.swift -o "$WORK/make-icon" 2>/dev/null

# Classic icon for all macOS versions.
"$WORK/make-icon" --iconset console "$WORK/AppIcon.iconset"
iconutil -c icns "$WORK/AppIcon.iconset" -o "$OUT/AppIcon.icns"

# Icon Composer icon with a dark appearance (macOS 26).
if xcrun --find actool >/dev/null 2>&1; then
  ICON="$WORK/AppIcon.icon"
  mkdir -p "$ICON/Assets"
  "$WORK/make-icon" --layer light "$ICON/Assets/console.png"
  "$WORK/make-icon" --layer dark "$ICON/Assets/console-dark.png"
  cat > "$ICON/icon.json" <<'JSON'
{
  "groups" : [
    {
      "layers" : [
        {
          "glass" : false,
          "image-name-specializations" : [
            { "value" : "console.png" },
            { "appearance" : "dark", "value" : "console-dark.png" }
          ],
          "name" : "Console"
        }
      ],
      "name" : "Console",
      "shadow" : { "kind" : "none", "opacity" : 0 },
      "specular" : false,
      "translucency" : { "enabled" : false, "value" : 0.5 }
    }
  ],
  "supported-platforms" : { "squares" : [ "macOS" ] }
}
JSON
  mkdir -p "$WORK/car"
  compiled=no
  for target in 14.2 26.0; do
    if xcrun actool "$ICON" --compile "$WORK/car" --platform macosx --target-device mac \
         --minimum-deployment-target "$target" --app-icon AppIcon --include-all-app-icons \
         --output-partial-info-plist "$WORK/partial.plist" --warnings --errors \
         --output-format human-readable-text >"$WORK/actool.log" 2>&1 && [ -f "$WORK/car/Assets.car" ]; then
      compiled=yes; break
    fi
  done
  if [ "$compiled" = yes ]; then
    cp "$WORK/car/Assets.car" "$OUT/Assets.car"
  else
    echo "warning: actool could not compile the Light/Dark icon (needs Xcode 26); using light icon only"
    cat "$WORK/actool.log" || true
  fi
fi
echo "App icon written to $OUT"
